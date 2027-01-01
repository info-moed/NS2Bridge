import CoreBluetooth
import Foundation
import os

/// Bluetooth diagnostics, in the system log: `log show --predicate 'subsystem == "local.ns2bridge"' --last 10m`
let bleLog = Logger(subsystem: "local.ns2bridge", category: "ble")

/// How often the controller reports over Bluetooth (the connection interval). The controller never asks for a
/// faster interval and macOS defaults to 30 ms; NS2 Bridge requests one through a private CoreBluetooth call
/// (bluetoothd latency levels, verified on hardware with the Pro: 7.5 ms → 133 reports/s, gyro included).
public enum BluetoothSpeed: String, CaseIterable, Identifiable, Sendable {
    case fastest, fast, standard
    public var id: String { rawValue }
    public var title: String { self == .fastest ? "Fastest" : self == .fast ? "Fast" : "Standard" }
    public var intervalMs: Double { self == .fastest ? 7.5 : self == .fast ? 15 : 30 }
    /// bluetoothd level: -12 "midi v2" (7.5 ms, events long enough for a 63-byte report; -25 "super-low" isn't),
    /// -7 "very-low" (15 ms), 0 "low" (10–30 ms, the chip picks 30: macOS's default).
    var latencyLevel: Int64 { self == .fastest ? -12 : self == .fast ? -7 : 0 }

    /// Fastest drops to Fast if reports collapse: ≈ 400 arrive in 3 s at 7.5 ms, a handful when the link fails
    /// (seen with bluetoothd's other 7.5 ms level), ≈ 200 even at 15 ms.
    static func fallsBack(reportsIn3Seconds n: Int) -> Bool { n < 150 }
}

/// Bluetooth LE link to a Switch 2-family controller (Pro Controller 2, NSO GameCube) — CoreBluetooth
/// central, no pairing/SMP (the controller drops the link if SMP is attempted). Layout per ndeadly
/// bluetooth_interface.md and hid_reports.md: each controller has its own input and rumble characteristics.
///
/// Latency: macOS picks the connection interval (the controller never requests one), so the
/// report rate is whatever bluetoothd grants (`ConnectedController.latency` measures it).
public final class BLELink: NSObject, @unchecked Sendable {
    public enum State: Equatable, Sendable {
        case off, unauthorized, idle, scanning, connecting(String), connected(String), failed(String)
    }

    static let service = CBUUID(string: "AB7DE9BE-89FE-49AD-828F-118F09DF7FD0")
    static let input05 = CBUUID(string: "AB7DE9BE-89FE-49AD-828F-118F09DF7FD2")
    static let input09 = CBUUID(string: "7492866C-EC3E-4619-8258-32755FFCC0F8")      // Pro Controller 2
    static let input0A = CBUUID(string: "8261CBA1-9435-420C-84D6-F0C75A2C8E4D")      // NSO GameCube
    static let rumble = CBUUID(string: "CC483F51-9258-427D-A939-630C31F72B05")       // Pro: output 0x02
    static let rumble03 = CBUUID(string: "3F8FB670-AB25-45BF-B540-38C72834D064")     // GameCube: output 0x03

    /// Product ID of the controller being connected / connected (from its advertisement).
    public private(set) var productID = NS2Device.proController2
    private var inputChar: CBUUID { productID == NS2Device.gameCubeNSO ? Self.input0A : Self.input09 }
    private var inputReportID: UInt8 { productID == NS2Device.gameCubeNSO ? GameCubeReport.inputID : ControllerState.reportID }
    private var rumbleChar: CBUUID { productID == NS2Device.gameCubeNSO ? Self.rumble03 : Self.rumble }
    static let command = CBUUID(string: "649D4AC9-8EB7-4E6C-AF44-1EA54FE5F005")
    static let commandAck = CBUUID(string: "C765A961-D9D8-4D36-A20A-5315B111836A")
    static let reportRate = CBUUID(string: "679D5510-5A24-4DEE-9557-95DF80486ECB")

    /// Called on the BLE queue with a report normalized to the USB layout (report ID 0x09 prepended).
    public var onReport: (([UInt8]) -> Void)?
    /// Called on the BLE queue, first with the state it has now: Bluetooth can be off or not allowed from the start.
    public var onState: ((State) -> Void)? { didSet { queue.async { [self] in onState?(state) } } }
    public var onAck: (([UInt8]) -> Void)?

    public private(set) var state: State = .off { didSet { if state != oldValue { onState?(state) } } }
    /// Wanted speed (applied at connect and when changed) and the one in effect: Fastest drops to Fast by
    /// itself if reports collapse at 7.5 ms (seen with bluetoothd's other 7.5 ms level).
    public var speed: BluetoothSpeed = .fastest {
        didSet { queue.async { [self] in if let p = peripheral { applySpeed(speed, to: p) } } }
    }
    public private(set) var effectiveSpeed: BluetoothSpeed = .standard
    private var reportsSinceSpeed = 0
    private var speedChange = 0

    private let queue = DispatchQueue(label: "ns2.ble", qos: .userInteractive)
    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var chars: [CBUUID: CBCharacteristic] = [:]
    private var wantScan = false
    private var notifyCounts: [String: Int] = [:]
    private var lastCountLog = Date.distantPast
    private var imuStamp: UInt32 = 0            // IMU timestamp of the latest 0x05 notification (0 = no motion)
    private var imuRetried = false
    /// Commands one at a time, each after the previous one's reply (see `BLECommandQueue`).
    private var commands = BLECommandQueue()
    private var stepTimeout: DispatchWorkItem?

    public override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: queue, options: [CBCentralManagerOptionShowPowerAlertKey: true])
    }

    private func applySpeed(_ s: BluetoothSpeed, to p: CBPeripheral) {
        // Standard makes no private call at connect (macOS's own choice); switching to it mid-connection
        // undoes an earlier request with the public level 0 ("low", macOS's default range).
        if s != .standard || effectiveSpeed != .standard { setConnectionLatency(s.latencyLevel, for: p) }
        effectiveSpeed = s
        reportsSinceSpeed = 0
        speedChange += 1
        guard s == .fastest else { return }
        queue.asyncAfter(deadline: .now() + 3) { [self, change = speedChange] in
            // Expect ≈ 400 reports in 3 s; the collapse seen at 7.5 ms left a handful.
            guard change == speedChange, peripheral === p, BluetoothSpeed.fallsBack(reportsIn3Seconds: reportsSinceSpeed) else { return }
            bleLog.notice("only \(self.reportsSinceSpeed, privacy: .public) reports in 3 s at 7.5 ms: dropping to 15 ms")
            setConnectionLatency(BluetoothSpeed.fast.latencyLevel, for: p)
            effectiveSpeed = .fast
        }
    }

    /// Private: -[CBCentralManager setDesiredConnectionLatency:forPeripheral:] (no entitlement needed; bluetoothd
    /// levels -25…2, see `BluetoothSpeed`). Level -22 "LEHID-5ms" is accepted but not applied on this Mac's chip.
    private func setConnectionLatency(_ level: Int64, for p: CBPeripheral) {
        let sel = NSSelectorFromString("setDesiredConnectionLatency:forPeripheral:")
        guard central.responds(to: sel) else { bleLog.notice("setDesiredConnectionLatency unavailable"); return }
        typealias F = @convention(c) (AnyObject, Selector, Int64, CBPeripheral) -> Void
        unsafeBitCast(central.method(for: sel), to: F.self)(central, sel, level, p)
        bleLog.notice("connection latency level \(level, privacy: .public) requested")
    }

    /// Start looking for a controller in sync mode (small button on top) or reconnecting.
    public func connect() {
        queue.async { [self] in
            wantScan = true
            if central.state == .poweredOn { startScan() }
        }
    }

    public func disconnect() {
        queue.asyncAfter(deadline: .now() + 0.05) { [self] in          // the end of a running vibration goes first
            wantScan = false
            central.stopScan()
            guard let p = peripheral else { state = .idle; return }
            central.cancelPeripheralConnection(p)
            centralManager(central, didDisconnectPeripheral: p, error: nil)      // now: macOS may say so only when the next one is here
        }
    }

    public var isConnected: Bool { if case .connected = state { return true } else { return false } }

    /// Over Bluetooth the input report is chosen by which characteristic is subscribed, not by the USB
    /// "select input report" command: the controller streams one input characteristic at a time.
    /// true = the common report 0x05 (buttons, sticks and plain motion data); false = the controller's own
    /// report (0x09 Pro, 0x0A GameCube).
    public private(set) var motionReports = false

    public func setMotionReports(_ on: Bool) {
        queue.async { [self] in
            let switchedOn = on && !motionReports
            motionReports = on
            applyInputSubscription()
            if switchedOn { checkMotionData() }
        }
    }

    /// Feature flags: 0x01 buttons, 0x02 sticks, 0x04 IMU, 0x20 rumble (ndeadly commands.md, command 0x0C).
    static let featureMask: [UInt8] = [0x0C, 0x91, 0x01, 0x02, 0x00, 0x04, 0x00, 0x00, 0x2F, 0x00, 0x00, 0x00]
    static let enableFeatures: [UInt8] = [0x0C, 0x91, 0x01, 0x04, 0x00, 0x04, 0x00, 0x00, 0x2F, 0x00, 0x00, 0x00]
    /// Motion over Bluetooth (verified on hardware): the IMU needs "configure features" (ndeadly's example
    /// parameters, meaning unknown), which the controller refuses (reply `0C 02`) while the IMU is enabled.
    /// So: IMU off, configure, IMU on. Until then report 0x05 streams with its IMU fields all zero.
    static let imuSetup: [[UInt8]] = [
        [0x0C, 0x91, 0x01, 0x05, 0x00, 0x04, 0x00, 0x00, 0x04, 0x00, 0x00, 0x00],                          // disable IMU
        [0x0C, 0x91, 0x01, 0x06, 0x00, 0x0A, 0x00, 0x00, 0x04, 0x00, 0x00, 0x00, 0x02, 0x02, 0x01, 0x00, 0x8A, 0x00],  // configure
        [0x0C, 0x91, 0x01, 0x04, 0x00, 0x04, 0x00, 0x00, 0x04, 0x00, 0x00, 0x00],                          // enable IMU
    ]
    /// "Get feature info" (read-only): reply byte 14 is the IMU's entry, 0x07 once motion is flowing
    /// (0x05 while it is enabled but not configured).
    static let featureInfo: [UInt8] = [0x0C, 0x91, 0x01, 0x01, 0x00, 0x04, 0x00, 0x00, 0x2F, 0x00, 0x00, 0x00]

    /// Safety net: if no motion data shows up 2 s after switching to 0x05, run the IMU setup once more.
    private func checkMotionData() {
        imuStamp = 0
        queue.asyncAfter(deadline: .now() + 2) { [self] in
            guard motionReports, peripheral != nil, productID == NS2Device.proController2 else { return }
            if imuStamp != 0 { bleLog.notice("motion data present"); return }
            guard !imuRetried else { bleLog.notice("motion data still zero after re-running the IMU setup"); return }
            imuRetried = true
            bleLog.notice("motion data zero 2 s after switching to 0x05: re-running the IMU setup")
            enqueue((Self.imuSetup + [Self.featureInfo]).map { .command($0) })
        }
    }

    /// Queue commands (and actions) to run in order, each command waiting for its reply (max 300 ms).
    private func enqueue(_ new: [BLECommandQueue.Step]) { perform(commands.enqueue(new)) }

    private func perform(_ outputs: [BLECommandQueue.Output]) {
        guard peripheral != nil else { commands.reset(); return }
        for o in outputs {
            switch o {
            case .run(let action):
                action()
            case .send(let c):
                stepTimeout?.cancel()
                write(c)
                let timeout = DispatchWorkItem { [weak self] in
                    guard let self, let a = self.commands.awaiting else { return }
                    bleLog.notice("no reply to \(String(format: "%02X %02X", a.command, a.sub), privacy: .public)")
                    self.perform(self.commands.timedOut())
                }
                stepTimeout = timeout
                queue.asyncAfter(deadline: .now() + .milliseconds(300), execute: timeout)
            }
        }
    }

    private func applyInputSubscription() {
        guard let p = peripheral, let own = chars[inputChar] else { return }
        let motion = chars[Self.input05]
        if motionReports, let motion {
            p.setNotifyValue(false, for: own)
            p.setNotifyValue(true, for: motion)
        } else {
            if let motion { p.setNotifyValue(false, for: motion) }
            p.setNotifyValue(true, for: own)
        }
        bleLog.notice("input subscription: \(self.motionReports ? "0x05 (motion)" : "own report", privacy: .public)")
    }

    private var rumbleFrame = 0
    /// Rumble: the USB output report (0x02 Pro, 0x03 GameCube, 64 B) → the controller's BLE rumble
    /// characteristic (first byte 0x00 instead of the report ID). While the link is busy only the newest frame
    /// waits, so rumble never lags behind, and its end always arrives.
    public func sendRumble(usbReport r: [UInt8]) {
        queue.async { [self] in
            rumbleFrame += 1
            guard let p = peripheral, let c = chars[rumbleChar] else { return }
            guard p.canSendWriteWithoutResponse else {
                queue.asyncAfter(deadline: .now() + 0.02) { [self, n = rumbleFrame] in if n == rumbleFrame { sendRumble(usbReport: r) } }
                return
            }
            var b = Array(r.prefix(productID == NS2Device.gameCubeNSO ? 42 : 41))
            b[0] = 0x00
            p.writeValue(Data(b), for: c, type: .withoutResponse)
        }
    }

    /// Send a 0x91-family command (byte 2 is forced to 0x01 = Bluetooth transport).
    public func command(_ bytes: [UInt8]) { queue.async { [self] in enqueue([.command(bytes)]) } }

    private func write(_ bytes: [UInt8]) {
        queue.async { [self] in
            guard let p = peripheral, let c = chars[Self.command] else { return }
            var b = bytes
            if b.count > 2 { b[2] = 0x01 }
            if b.first != 0x0B {                      // not the periodic battery reads
                bleLog.notice("command \(b.prefix(18).map { String(format: "%02X", $0) }.joined(separator: " "), privacy: .public)")
            }
            p.writeValue(Data(b), for: c, type: c.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse)
        }
    }

    private func startScan() {
        state = .scanning
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    /// Nintendo company ID 0x0553, then 01 00 03, VID 057E, PID (LE).
    static func productID(fromManufacturerData d: Data) -> Int? {
        let b = [UInt8](d)
        guard b.count >= 9, b[0] == 0x53, b[1] == 0x05, b[5] == 0x7E, b[6] == 0x05 else { return nil }
        let pid = Int(b[7]) | Int(b[8]) << 8
        return ControllerKind(productID: pid) != nil ? pid : nil       // not a Joy-Con 2
    }

    private func runInit() {
        // Mirrors the console's Pro Controller bring-up (ndeadly bluetooth_interface.md), minus pairing.
        let seq: [[UInt8]] = [
            [0x07, 0x91, 0x01, 0x01, 0x00, 0x00, 0x00, 0x00],
            [0x16, 0x91, 0x01, 0x01, 0x00, 0x00, 0x00, 0x00],
            NS2Command.setPlayerLED(0x01),
            Self.featureMask,
            [0x11, 0x91, 0x01, 0x03, 0x00, 0x00, 0x00, 0x00],
            [0x0A, 0x91, 0x01, 0x08, 0x00, 0x14, 0x00, 0x00, 0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
             0x35, 0x00, 0x46, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00],
            Self.enableFeatures,
        ] + (productID == NS2Device.proController2 ? Self.imuSetup + [Self.featureInfo] : []) + [
            [0x0A, 0x91, 0x01, 0x02, 0x00, 0x04, 0x00, 0x00, 0x03, 0x00, 0x00, 0x00],  // "connected" vibration
        ]
        // Then the "set report rate?" descriptor write the console does (meaning unconfirmed), on both input
        // characteristics: the controller's own report and the common 0x05 one (motion).
        enqueue(seq.map { .command($0) } + [.run { [self] in
            guard let p = peripheral else { return }
            for uuid in [inputChar, Self.input05] {
                guard let c = chars[uuid], let d = c.descriptors?.first(where: { $0.uuid == Self.reportRate }) else {
                    bleLog.notice("no report-rate descriptor on \(uuid.uuidString, privacy: .public)")
                    continue
                }
                p.writeValue(Data([0x85, 0x00]), for: d)
                bleLog.notice("report-rate descriptor written on \(uuid.uuidString, privacy: .public)")
            }
        }])
    }
}

extension BLELink: CBCentralManagerDelegate, CBPeripheralDelegate {
    public func centralManagerDidUpdateState(_ c: CBCentralManager) {
        if c.state != .poweredOn, let p = peripheral { centralManager(c, didDisconnectPeripheral: p, error: nil) }   // macOS may not say so
        switch c.state {
        case .poweredOn: if wantScan { startScan() } else { state = .idle }
        case .unauthorized: state = .unauthorized
        default: state = .off
        }
    }

    public func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral,
                               advertisementData ad: [String: Any], rssi: NSNumber) {
        guard peripheral == nil, let d = ad[CBAdvertisementDataManufacturerDataKey] as? Data,
              let pid = Self.productID(fromManufacturerData: d) else { return }
        c.stopScan()
        peripheral = p
        productID = pid
        p.delegate = self
        state = .connecting(NS2Device.names[pid] ?? "Controller")
        c.connect(p)
    }

    public func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        p.discoverServices([Self.service])
    }

    public func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        guard p === peripheral else { return }
        peripheral = nil
        state = .failed(error?.localizedDescription ?? "connection failed")
    }

    public func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        guard p === peripheral else { return }   // a late goodbye from the one before
        peripheral = nil
        chars.removeAll()
        motionReports = false                    // the next controller may be a GameCube
        imuRetried = false
        effectiveSpeed = .standard
        commands.reset()
        stepTimeout?.cancel()
        guard c.state == .poweredOn else { return }
        if wantScan { startScan() } else { state = .idle }   // auto-rescan: press sync again to reconnect
    }

    public func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let s = p.services?.first(where: { $0.uuid == Self.service }) else {
            state = .failed("Nintendo service not found"); return
        }
        p.discoverCharacteristics(nil, for: s)
    }

    public func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        for c in s.characteristics ?? [] { chars[c.uuid] = c }
        guard let input = chars[inputChar] else { state = .failed("input characteristic not found"); return }
        p.discoverDescriptors(for: input)
        if let motion = chars[Self.input05] { p.discoverDescriptors(for: motion) }
        bleLog.notice("characteristics: \(self.chars.keys.map(\.uuidString).sorted().joined(separator: ", "), privacy: .public)")
        if let ack = chars[Self.commandAck] { p.setNotifyValue(true, for: ack) }
        applyInputSubscription()                  // the controller's own report, or 0x05 if motion is wanted
        applySpeed(speed, to: p)
        runInit()
        if case .connecting(let name) = state { state = .connected(name) }
    }

    public func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        bleLog.notice("notify \(c.isNotifying ? "on" : "off", privacy: .public) for \(c.uuid.uuidString, privacy: .public)\(error.map { " error: \($0.localizedDescription)" } ?? "", privacy: .public)")
    }

    public func peripheral(_ p: CBPeripheral, didWriteValueFor d: CBDescriptor, error: Error?) {
        if let error { bleLog.notice("descriptor write failed: \(error.localizedDescription, privacy: .public)") }
    }

    public func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard let v = c.value else { return }
        notifyCounts[c.uuid.uuidString, default: 0] += 1
        let now = Date()
        if now.timeIntervalSince(lastCountLog) > 5 {
            lastCountLog = now
            let imu = c.uuid == Self.input05 && v.count >= 46 ? " imu-ts \(v[42]) \(v[43]) \(v[44]) \(v[45])" : ""
            bleLog.notice("notifications in 5 s: \(self.notifyCounts.map { "\($0.key.prefix(8))=\($0.value)" }.sorted().joined(separator: " "), privacy: .public)\(imu, privacy: .public)")
            notifyCounts.removeAll()
        }
        if c.uuid == inputChar || c.uuid == Self.input05 { reportsSinceSpeed += 1 }
        if c.uuid == inputChar {
            onReport?([inputReportID] + [UInt8](v))    // BLE omits the report ID
        } else if c.uuid == Self.input05 {
            if v.count >= 46 { imuStamp = Report05.u32([UInt8](v), 42) }
            onReport?([Report05.id] + [UInt8](v))
        } else if c.uuid == Self.commandAck {
            let r = [UInt8](v)
            if r.first == 0x0C {                      // feature replies (flash replies carry the serial: not logged)
                bleLog.notice("reply \(r.prefix(20).map { String(format: "%02X", $0) }.joined(separator: " "), privacy: .public)")
            }
            if let next = commands.reply(r) { perform(next) }
            onAck?(r)
        }
    }
}
