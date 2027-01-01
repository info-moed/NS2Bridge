import XCTest
@testable import NS2Kit

/// Switch games (nxnative's engine): the pad stream, the Switch frame, vibration, and the game's settings file.
final class SwitchGamesTests: XCTestCase {
    private func bit(_ b: SwitchPad.Button) -> UInt32 { 1 << UInt32(b.rawValue) }

    func testProButtonsAreOneToOne() {
        let p = SwitchPad(player: 1, kind: .switch2Pro, pressed: ["A", "ZR", "−", "↑", "LS", "HOME"],
                          left: SIMD2(1, -1), right: SIMD2(0, 0.5), motion: nil, sampleNanos: 0)
        XCTAssertEqual(p.buttons, bit(.a) | bit(.zr) | bit(.minus) | bit(.up) | bit(.stickL))
        XCTAssertEqual(p.sticks, [32767, -32767, 0, 16384])               // +y up, as nn::hid
        XCTAssertNil(p.accel)
    }

    func testClassicControllersUseTheirSwitchPositions() {
        // N64: as its own Switch 1 report puts them (C buttons on Y / X / ZR / −, Z on ZL, ZR on the stick click)
        let n = SwitchPad(player: 2, kind: .n64, pressed: ["C↑", "C←", "C↓", "C→", "Z", "ZR", "START"],
                          left: .zero, right: .zero, motion: nil, sampleNanos: 0)
        XCTAssertEqual(n.buttons, bit(.y) | bit(.x) | bit(.zr) | bit(.minus) | bit(.zl) | bit(.stickL) | bit(.plus))
        // GameCube: as its report 0x0A puts them (Z on ZR, the trigger clicks on L / R)
        let g = SwitchPad(player: 3, kind: .gameCube, pressed: ["Z", "L", "R", "ZL", "START", "C"],
                          left: .zero, right: .zero, motion: nil, sampleNanos: 0)
        XCTAssertEqual(g.buttons, bit(.zr) | bit(.l) | bit(.r) | bit(.zl) | bit(.plus))
    }

    func testSwitchFrame() {
        // Flat on a table: SDL reads +1 g out of the face; the Switch reads gravity's direction, (0, 0, -1).
        let flat = SwitchPad.switchFrame(MotionSample(timestampMicros: 0, accel: SIMD3(0, 1, 0), gyro: .zero, temperatureC: 25))
        XCTAssertEqual(flat.accel, SIMD3<Float>(0, 0, -1))
        // Nose up (top edge raised, toward the ceiling): gravity points back toward the player (-y on the Switch);
        // in SDL the specific force points toward the top edge, which is -z.
        let noseUp = SwitchPad.switchFrame(MotionSample(timestampMicros: 0, accel: SIMD3(0, 0, -1), gyro: .zero, temperatureC: 25))
        XCTAssertEqual(noseUp.accel, SIMD3<Float>(0, -1, 0))
        // Turning left (yaw, about the face normal) stays a turn about +z; pitch about +x stays +x.
        let turn = SwitchPad.switchFrame(MotionSample(timestampMicros: 0, accel: .zero, gyro: SIMD3(180, 90, 0), temperatureC: 25))
        XCTAssertEqual(turn.gyro.x, .pi, accuracy: 1e-5)
        XCTAssertEqual(turn.gyro.z, .pi / 2, accuracy: 1e-5)
        XCTAssertEqual(turn.gyro.y, 0, accuracy: 1e-6)
    }

    func testPadPacketLayout() {
        var p = SwitchPad(player: 2, productID: 0x2069)
        p.buttons = 0x0000_2201; p.sticks = [1, -2, 3, -4]
        p.accel = SIMD3(0.5, -0.25, -1); p.gyro = SIMD3(1, 2, 3); p.sampleNanos = 0x0102_0304_0506_0708
        let b = SwitchPad.packet([p])
        XCTAssertEqual(b.count, 6 + 48)
        XCTAssertEqual(Array(b[0..<6]), Array("NS2N".utf8) + [1, 1])
        XCTAssertEqual(b[6], 2)
        XCTAssertEqual(b[7], 1)                                             // motion valid
        XCTAssertEqual(Array(b[8..<10]), [0x69, 0x20])
        XCTAssertEqual(Array(b[10..<14]), [0x01, 0x22, 0, 0])
        XCTAssertEqual(Array(b[14..<16]), [1, 0])
        XCTAssertEqual(Array(b[16..<18]), [0xFE, 0xFF])
        XCTAssertEqual(Array(b[22..<26]), Array(withUnsafeBytes(of: Float(0.5).bitPattern.littleEndian, Array.init)))
        XCTAssertEqual(Array(b[46..<54]), [8, 7, 6, 5, 4, 3, 2, 1])
    }

    /// Games and emulators find buttons by name: every name a controller reports must reach both pads, except these.
    func testEveryButtonNameReachesThePads() {
        let unused: [ControllerKind: (dsu: Set<String>, nx: Set<String>)] = [
            .switch2Pro: (["C"], ["C", "GL", "GR", "HOME", "CAPTURE"]), .gameCube: ([], ["C", "HOME", "CAPTURE"]), .n64: ([], ["HOME", "CAPTURE"])]
        for kind in ControllerKind.allCases {
            func dsu(_ on: Set<String>) -> DSUServer.Pad {
                DSUServer.Pad(ControllerInput(kind: kind, pressed: on, sticks: [], battery: 1, charging: false, externalPower: false), left: .zero, right: .zero)
            }
            func nx(_ on: Set<String>) -> SwitchPad { SwitchPad(player: 1, kind: kind, pressed: on, left: .zero, right: .zero, motion: nil, sampleNanos: 0) }
            XCTAssertEqual(Set(kind.buttonNames.filter { dsu([$0]) == dsu([]) }), unused[kind]?.dsu, "\(kind) in emulators and SDL games")
            XCTAssertEqual(Set(kind.buttonNames.filter { nx([$0]) == nx([]) }), unused[kind]?.nx, "\(kind) in Switch games")
        }
    }

    func testVibration() {
        var b: [UInt8] = Array("NS2Q".utf8) + [1, 3, 0, 0]
        for f: Float in [0.5, 160, 0.25, 320, 2, 110, -1, .nan] { b += withUnsafeBytes(of: f.bitPattern.littleEndian, Array.init) }
        let v = SwitchVibration.parse(b)
        XCTAssertEqual(v?.player, 3)
        XCTAssertEqual(v?.left.low.amplitude, 0.5)
        XCTAssertEqual(v?.left.high.hertz, 320)
        XCTAssertEqual(v?.right.low.amplitude, 1)                          // clamped
        XCTAssertEqual(v?.right.high.amplitude, 0)
        XCTAssertEqual(v?.right.high.hertz, 0)                             // NaN → 0
        XCTAssertNil(SwitchVibration.parse(Array(b.prefix(39))))
        XCTAssertEqual(SwitchVibration.pitchCode(hertz: 110), 333)
        XCTAssertEqual(SwitchVibration.pitchCode(hertz: 220), 429)
        XCTAssertEqual(SwitchVibration.pitchCode(hertz: 0), 0)
        XCTAssertEqual(SwitchVibration.pitchCode(hertz: 1e9), 1023)
        let l = SwitchVibration.level(v!.left)
        XCTAssertEqual(l.lowFreq, SwitchVibration.pitchCode(hertz: 160))
        XCTAssertEqual(l.high, 0.25)
    }

    func testSettingsFileBlock() {
        let helper = "/Applications/NS2 Bridge.app/Contents/Resources/ns2rumble.dylib"
        let on = SwitchGames.updated("", helperPath: helper)
        XCTAssertEqual(SwitchGames.helperPath(in: on), helper)
        XCTAssertEqual(SwitchGames.updated(on, helperPath: helper), on)    // idempotent
        XCTAssertEqual(SwitchGames.updated(on, helperPath: nil), "")       // nothing else: the file goes

        // The player's own lines stay, below the block; their libraries are loaded too.
        let mine = "DM_OPMODE=0\nDYLD_INSERT_LIBRARIES=/x/mine.dylib\n"
        let both = SwitchGames.updated(mine, helperPath: helper)
        XCTAssertTrue(both.hasPrefix(SwitchGames.blockStart))
        XCTAssertTrue(both.contains("DYLD_INSERT_LIBRARIES=\(helper):/x/mine.dylib\n"))
        XCTAssertTrue(both.hasSuffix("\n" + mine))
        XCTAssertEqual(SwitchGames.updated(both, helperPath: nil), mine)
        XCTAssertTrue(SwitchGames.updated("DYLD_INSERT_LIBRARIES = /x/mine.dylib\r\n", helperPath: helper).contains("DYLD_INSERT_LIBRARIES=\(helper):/x/mine.dylib\n"))
        // A moved NS2 Bridge: the block is rewritten, not duplicated.
        let moved = SwitchGames.updated(both, helperPath: "/new/ns2rumble.dylib")
        XCTAssertEqual(moved.components(separatedBy: SwitchGames.blockStart).count, 2)
        XCTAssertTrue(moved.contains("DYLD_INSERT_LIBRARIES=/new/ns2rumble.dylib:/x/mine.dylib\n"))
        // A block somebody edited still goes: Windows line ends, no end marker, no markers at all, pasted twice, 1.0.1's first wording.
        for edited in [both.replacingOccurrences(of: "\n", with: "\r\n"), both.replacingOccurrences(of: SwitchGames.blockEnd + "\n", with: ""),
                       both.split(separator: "\n").filter { !$0.hasPrefix("#") }.joined(separator: "\n"), on + both,
                       both.replacingOccurrences(of: SwitchGames.blockStart, with: "# >>> NS2 Bridge: its controllers in this game (Games tab; remove the block to stop)")] {
            let off = SwitchGames.updated(edited, helperPath: nil)
            XCTAssertFalse(off.contains("ns2rumble") || off.contains("NS2 Bridge"), edited)
            XCTAssertTrue(off.contains("DM_OPMODE=0") && off.contains("DYLD_INSERT_LIBRARIES=/x/mine.dylib"), edited)
        }
    }

    func testDetectAndToggle() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ns2-switchgames-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let app = root.appendingPathComponent("Apps/Switch/Some Game.app")
        try fm.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        try (["DMTitleID": "0100AAAABBBBC000", "CFBundleName": "Some Game"] as NSDictionary)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        let engine = app.appendingPathComponent("Contents/MacOS/dmhost")
        XCTAssertTrue(fm.createFile(atPath: engine.path, contents: Data(), attributes: [.posixPermissions: 0o755]))
        let other = root.appendingPathComponent("Apps/Other.app/Contents")
        try fm.createDirectory(at: other, withIntermediateDirectories: true)

        XCTAssertEqual(SwitchGames.titleID(of: app), "0100AAAABBBBC000")
        XCTAssertEqual(SwitchGames.title(of: app), "Some Game")
        XCTAssertEqual(SwitchGames.discover(in: [root.appendingPathComponent("Apps")]).map(\.lastPathComponent), ["Some Game.app"])

        let home = root.appendingPathComponent("home")
        XCTAssertFalse(SwitchGames.isEnabled(titleID: "0100AAAABBBBC000", home: home))
        let helper = root.appendingPathComponent("NS2 Bridge.app/ns2rumble.dylib")
        try fm.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("v1".utf8).write(to: helper)
        try SwitchGames.set(titleID: "0100AAAABBBBC000", helper: helper, home: home)
        XCTAssertTrue(SwitchGames.isEnabled(titleID: "0100AAAABBBBC000", home: home))
        try fm.removeItem(at: helper.deletingLastPathComponent())            // NS2 Bridge deleted: the file the block names stays
        let env = try String(contentsOf: SwitchGames.settingsFile(titleID: "0100AAAABBBBC000", home: home), encoding: .utf8)
        let copy = try XCTUnwrap(SwitchGames.helperPath(in: env))
        XCTAssertEqual(fm.contents(atPath: copy), Data("v1".utf8))
        try fm.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("v2".utf8).write(to: helper)                                // an update brings a new helper
        let running = try FileHandle(forReadingFrom: URL(fileURLWithPath: copy))
        try SwitchGames.set(titleID: "0100AAAABBBBC000", helper: helper, home: home)
        XCTAssertEqual(fm.contents(atPath: copy), Data("v2".utf8))
        XCTAssertEqual(running.readDataToEndOfFile(), Data("v1".utf8), "a running game keeps the file it loaded")
        let inode = try fm.attributesOfItem(atPath: copy)[.systemFileNumber] as? Int
        try SwitchGames.set(titleID: "0100AAAABBBBC000", helper: helper, home: home)
        XCTAssertEqual(try fm.attributesOfItem(atPath: copy)[.systemFileNumber] as? Int, inode, "written only when it changed")
        try SwitchGames.set(titleID: "0100AAAABBBBC000", helper: nil, home: home)
        XCTAssertFalse(fm.fileExists(atPath: SwitchGames.settingsFile(titleID: "0100AAAABBBBC000", home: home).path))
        XCTAssertFalse(fm.fileExists(atPath: copy))

        // The player's own file in an old text format: an error, and not one byte changes.
        let file = SwitchGames.settingsFile(titleID: "0100AAAABBBBC000", home: home)
        let odd = Data("NAME=caf".utf8) + [0xE9, 0x0A]
        try odd.write(to: file)
        XCTAssertThrowsError(try SwitchGames.set(titleID: "0100AAAABBBBC000", helper: helper, home: home))
        XCTAssertThrowsError(try SwitchGames.set(titleID: "0100AAAABBBBC000", helper: nil, home: home))
        XCTAssertEqual(try Data(contentsOf: file), odd)

        // The player's file is a link into a synced folder: the link stays, the file behind it gets the block and loses it again.
        let synced = root.appendingPathComponent("synced.txt"), set = { try SwitchGames.set(titleID: "0100AAAABBBBC000", helper: $0, home: home) }
        try fm.removeItem(at: file); try fm.createSymbolicLink(at: file, withDestinationURL: synced)
        XCTAssertThrowsError(try set(helper), "the folder isn't there now")
        for mine in ["DM_OPMODE=0\n", ""] {
            try Data(mine.utf8).write(to: synced)
            try set(helper); XCTAssertTrue(try String(contentsOf: synced, encoding: .utf8).contains("ns2rumble"))
            try set(nil); XCTAssertEqual(try String(contentsOf: synced, encoding: .utf8), mine)
            XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: file.path), synced.path)
        }
    }
}
