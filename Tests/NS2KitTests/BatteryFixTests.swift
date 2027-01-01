import XCTest
@testable import NS2Kit

final class BatteryFixTests: XCTestCase {
    private func reading(_ mv: Int, level: Double = 0.5, charging: Bool = false, external: Bool = false) -> BatteryReading {
        BatteryReading(millivolts: mv, level: level, charging: charging, externalPower: external)
    }
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private static let volts = (0...1000).map { p in (3270...4200).first { BatteryCurve.typicalLiPo.percent(millivolts: $0) >= Double(p) / 10 }! }
    private func volt(_ p: Double) -> Int { Self.volts[Int((p * 10).rounded())] }

    /// The Pro ends every charge at raw 3734; 24 h and 48 h into a real discharge it read 3335 and 3187.
    func testSwitch2VoltageIsOnTheCellScale() {
        func percent(_ raw: Int) -> Double {
            var r = [UInt8](repeating: 0, count: 64); r[32] = UInt8(raw & 255); r[33] = UInt8(raw >> 8)
            return BatteryCurve.typicalLiPo.percent(millivolts: Report05.millivolts(r) ?? 0)
        }
        XCTAssertEqual(percent(3734), 100, accuracy: 1)
        XCTAssertEqual(percent(3335), 54, accuracy: 10)
        XCTAssertEqual(percent(3187), 10, accuracy: 10)
        XCTAssertTrue(reading(4188, level: percent(3720) / 100, external: true).isFull)       // the reading right after a charge
    }

    func testTimesAndCyclesCountOnceAtOneReadingPerTenSeconds() {
        var r = BatteryRecord(key: "x", kind: .n64)
        for i in 0...1080 { r.add(reading(volt(Double(i) / 10.8), charging: true, external: true), at: t0 + Double(i) * 10) }
        XCTAssertEqual(r.chargingSeconds, 3 * 3600, accuracy: 1)
        XCTAssertEqual(r.cycles, 1, accuracy: 0.02)
        let n = r.samples.count                                                                // the clock is set back 2 h
        for i in 1...60 { r.add(reading(4000), at: t0 + 3600 + Double(i) * 60) }
        XCTAssertGreaterThan(r.samples.count - n, 50)
    }

    func testBreaksDoNotCountInTheDrainRate() throws {
        var r = BatteryRecord(key: "x", kind: .switch2Pro), p = 90.0, t = t0                 // 5 % an hour, one hour switched off
        for i in 0..<120 { r.add(reading(volt(p)), at: t); t += i == 60 ? 3600 : 60; p -= i == 60 ? 0 : 5.0 / 60 }
        XCTAssertEqual(try XCTUnwrap(r.ratePerHour(window: 1e6, now: t)), -5, accuracy: 0.3)
    }

    func testTimeOnTheCableDoesNotCountInTheDrainRate() throws {
        var r = BatteryRecord(key: "x", kind: .switch2Pro)                                     // full on the cable, then 12 % an hour
        for i in 0..<20 { r.add(reading(volt(100), external: true), at: t0 + Double(i) * 60) }
        for i in 20..<55 { r.add(reading(volt(100 - Double(i - 20) / 5)), at: t0 + Double(i) * 60) }
        XCTAssertEqual(try XCTUnwrap(r.ratePerHour(window: 1e6, now: t0 + 3300)), -12, accuracy: 0.5)
    }

    /// Made-up data in the form 1.0.0 saved it (its raw voltages, times counted 3.5 times, one Demo mode reading).
    func testRecordsFrom100AreImportedOnceAndCountedAgain() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let samples = (0..<60).map { #"{"t":\#(800_000_000 + $0 * 60),"mv":\#(3335 - $0 / 10),"level":0.89,"charging":false,"external":false}"# }
            + [#"{"t":800009000,"mv":3950,"level":0.89,"charging":false,"external":false}"#]
        let old = #"{"switch2Pro":{"key":"switch2Pro","kind":"switch2Pro","firstSeen":800000000,"samples":[\#(samples.joined(separator: ","))],"cycles":1.5,"#
            + #""chargingSeconds":0,"batterySeconds":12390,"maxMillivolts":3953,"minMillivolts":3330,"calibration":{"stage":"waitingForFull","started":800000000,"points":[]},"#
            + #""curve":{"measured":false,"points":[[3270,0],[4200,100]]},"lifeTests":[{"id":"00000000-0000-0000-0000-000000000001","date":800000000,"minutes":60,"drainPerHour":0.8,"withRumble":false,"projectedHoursFull":120}]}}"#
        let n64 = old.replacingOccurrences(of: "switch2Pro", with: "n64").replacingOccurrences(of: #""measured":false"#, with: #""measured":true"#)
        try Data((old.dropLast() + "," + n64.dropFirst()).utf8).write(to: dir.appendingPathComponent("battery.json"))
        let store = BatteryRecord.load(from: dir), r = try XCTUnwrap(store["switch2Pro"])
        XCTAssertEqual(store["n64"]?.curve, .typicalLiPo, "1.0.0 calculated it wrongly")
        XCTAssertEqual(store["n64"]?.lifeTests.count, 1)
        XCTAssertEqual(r.batterySeconds, 59 * 60, accuracy: 1)
        XCTAssertEqual(r.maxMillivolts, 3335 * 7 / 8 + 933)
        XCTAssertEqual(r.percent(reading(r.maxMillivolts!)), 54, accuracy: 10)
        XCTAssertTrue(r.lifeTests.isEmpty && r.curve == .typicalLiPo && r.calibration?.stage == .waitingForFull)
        try JSONEncoder().encode(store).write(to: dir.appendingPathComponent(BatteryRecord.fileName))
        XCTAssertEqual(BatteryRecord.load(from: dir), store)                                   // not converted again
    }

    private func calibrate(_ steps: (inout CalibrationRun, inout Date, inout Double) -> Void) -> CalibrationRun {
        var run = CalibrationRun(), now = t0, p = 100.0
        run.add(reading(4200, level: 1, external: true), at: now)
        steps(&run, &now, &p)
        return run
    }
    private func play(_ hours: Double, _ run: inout CalibrationRun, _ now: inout Date, _ p: inout Double) {      // a 40 h battery
        for _ in 0..<Int(hours * 60) where p > 0 && run.stage == .discharging { now += 60; p -= 100 / 2400; run.add(reading(volt(max(0, p))), at: now) }
    }
    private func worst(_ run: CalibrationRun) throws -> Double {
        let c = try XCTUnwrap(run.curve())
        return (3300...4200).map { abs(c.percent(millivolts: $0) - BatteryCurve.typicalLiPo.percent(millivolts: $0)) }.max()!
    }

    func testCalibrationIgnoresDaysSwitchedOff() throws {
        let run = calibrate { r, t, p in play(8, &r, &t, &p); t += 3 * 86400; play(40, &r, &t, &p) }
        XCTAssertEqual(run.stage, .done)
        XCTAssertLessThan(try worst(run), 5)
    }
    func testCalibrationStoppedEarlyKeepsTheTypicalTail() throws {
        XCTAssertLessThan(try worst(calibrate { r, t, p in play(8, &r, &t, &p) }), 5)
    }
    func testCalibrationEndsWhenChargedLowAndStartsOverWhenChargedHalfway() throws {
        let low = calibrate { r, t, p in play(38, &r, &t, &p); t += 10; r.add(reading(3900, charging: true, external: true), at: t) }
        XCTAssertEqual(low.stage, .done)
        XCTAssertLessThan(try worst(low), 5)
        XCTAssertEqual(calibrate { r, t, p in play(20, &r, &t, &p); t += 10; r.add(reading(3900, charging: true, external: true), at: t) }.stage, .waitingForFull)
        XCTAssertEqual(calibrate { r, t, p in play(20, &r, &t, &p); t += 86400; r.add(reading(volt(p - 10)), at: t) }.stage, .waitingForFull)    // used elsewhere
        XCTAssertEqual(calibrate { r, t, _ in t += 72000; r.add(reading(volt(54)), at: t) }.stage, .waitingForFull)                             // … right after the charge
    }
}
