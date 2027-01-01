import Foundation

/// A controller as a Switch game sees it: what NS2 Bridge's game helper hands to nxnative's engine (the Mac
/// host behind NX2Apple and nxnative game apps) for one player. Buttons are `nn::hid::NpadButton` bits, at the
/// positions each controller reports to a Switch itself, so a game reads it as on the console: the Switch 2 Pro
/// as a Pro Controller, the NSO N64 with its C buttons on Y / X / ZR / − (as its own Switch 1 report puts them),
/// the NSO GameCube with Z on ZR and its trigger clicks on L / R (as its report 0x0A puts them).
///
/// Packet (little-endian): "NS2N" u8 version (1) u8 count, then per controller 48 bytes:
///   u8 player (1-based) · u8 flags (bit 0 motion valid) · u16 product ID
///   · u32 NpadButton bits · i16 × 4 sticks (left x, left y, right x, right y; ±32767, y up)
///   · f32 × 3 acceleration (G, Switch frame) · f32 × 3 angular velocity (rad/s, Switch frame)
///   · u64 sample time (ns, the Mac's uptime clock: `mach_absolute_time` in ns, which the engine also uses)
public struct SwitchPad: Equatable, Sendable {
    public var player: UInt8
    public var productID: UInt16
    public var buttons: UInt32 = 0
    public var sticks: [Int16] = [0, 0, 0, 0]
    public var accel: SIMD3<Float>?
    public var gyro: SIMD3<Float> = .zero
    public var sampleNanos: UInt64 = 0

    /// `nn::hid::NpadButton` bits (the same numbering nxnative's `DM_BTN_*` uses).
    public enum Button: Int {
        case a, b, x, y, stickL, stickR, l, r, zl, zr, plus, minus, left, up, right, down
    }

    public init(player: UInt8, productID: UInt16) { self.player = player; self.productID = productID }

    /// From a controller's named buttons (`ControllerInput.pressed`), calibrated sticks (−1…1, +y up) and its
    /// bias-corrected motion sample (SDL frame, see `MotionSample`). `sampleNanos`: when the sample arrived on
    /// the Mac (uptime ns).
    public init(player: Int, kind: ControllerKind, pressed: Set<String>, left: SIMD2<Double>, right: SIMD2<Double>,
                motion: MotionSample?, sampleNanos: UInt64) {
        self.init(player: UInt8(clamping: player), productID: UInt16(kind.productID))
        let map: [(String, Button)]
        switch kind {
        case .switch2Pro:
            map = [("A", .a), ("B", .b), ("X", .x), ("Y", .y), ("LS", .stickL), ("RS", .stickR), ("L", .l), ("R", .r),
                   ("ZL", .zl), ("ZR", .zr), ("+", .plus), ("−", .minus)]
        case .gameCube:
            map = [("A", .a), ("B", .b), ("X", .x), ("Y", .y), ("L", .l), ("R", .r), ("ZL", .zl), ("Z", .zr),
                   ("START", .plus)]
        case .n64:
            map = [("A", .a), ("B", .b), ("C↑", .y), ("C←", .x), ("C↓", .zr), ("C→", .minus), ("L", .l), ("R", .r),
                   ("Z", .zl), ("ZR", .stickL), ("START", .plus)]
        }
        let dpad: [(String, Button)] = [("↑", .up), ("↓", .down), ("←", .left), ("→", .right)]
        for (name, b) in map + dpad where pressed.contains(name) { buttons |= 1 << UInt32(b.rawValue) }
        func axis(_ v: Double) -> Int16 { Int16(max(-32767, min(32767, (v * 32767).rounded()))) }
        sticks = [axis(left.x), axis(left.y), axis(right.x), axis(right.y)]
        if let m = motion {
            let s = Self.switchFrame(m)
            accel = s.accel; gyro = s.gyro
            self.sampleNanos = sampleNanos
        }
    }

    /// SDL frame (+x right, +y out of the face, +z toward the player; accelerometer as specific force in g,
    /// gyro in °/s) → the Switch's six-axis frame (+x right, +y forward, +z out of the face; acceleration as the
    /// direction of gravity, so a controller lying flat reads (0, 0, −1); angular velocity in rad/s).
    public static func switchFrame(_ m: MotionSample) -> (accel: SIMD3<Float>, gyro: SIMD3<Float>) {
        let a = m.accel, g = m.gyro * (.pi / 180)
        return (SIMD3(Float(-a.x), Float(a.z), Float(-a.y)), SIMD3(Float(g.x), Float(-g.z), Float(g.y)))
    }

    public static func packet(_ pads: [SwitchPad]) -> [UInt8] {
        var p: [UInt8] = Array("NS2N".utf8) + [1, UInt8(min(pads.count, 8))]
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { p += $0 } }
        func put(_ f: Float) { put(f.bitPattern) }
        for s in pads.prefix(8) {
            p += [s.player, s.accel != nil ? 1 : 0]
            put(s.productID); put(s.buttons)
            for v in s.sticks.prefix(4) { put(v) }
            let a = s.accel ?? .zero
            put(a.x); put(a.y); put(a.z); put(s.gyro.x); put(s.gyro.y); put(s.gyro.z)
            put(s.sampleNanos)
        }
        return p
    }
}

/// A Switch game's vibration for one player, as nxnative's engine hands it to the helper (`dm_haptic_state`):
/// per motor (left, right) the low and high band's amplitude (0…1) and frequency (Hz).
///
/// Packet (helper → NS2 Bridge, little-endian): "NS2Q" u8 version (1) u8 player (1-based) u16 reserved,
/// then f32 × 8: left amp low, left freq low, left amp high, left freq high, then the same for the right motor.
public struct SwitchVibration: Equatable, Sendable {
    public struct Band: Equatable, Sendable {
        public var amplitude: Double, hertz: Double
        public init(amplitude: Double, hertz: Double) { self.amplitude = amplitude; self.hertz = hertz }
    }
    public struct Motor: Equatable, Sendable {
        public var low: Band, high: Band
        public init(low: Band, high: Band) { self.low = low; self.high = high }
    }
    public var player: Int
    public var left: Motor, right: Motor

    public init(player: Int, left: Motor, right: Motor) { self.player = player; self.left = left; self.right = right }

    public static func parse(_ b: [UInt8]) -> SwitchVibration? {
        guard b.count >= 40, b[0..<4].elementsEqual("NS2Q".utf8), b[4] == 1 else { return nil }
        func f(_ i: Int) -> Double {
            let v = Double(Float(bitPattern: Report05.u32(b, 8 + 4 * i)))
            return v.isFinite ? v : 0
        }
        func motor(_ k: Int) -> Motor {
            Motor(low: Band(amplitude: max(0, min(1, f(4 * k))), hertz: f(4 * k + 1)),
                  high: Band(amplitude: max(0, min(1, f(4 * k + 2))), hertz: f(4 * k + 3)))
        }
        return SwitchVibration(player: Int(b[5]), left: motor(0), right: motor(1))
    }

    /// HD Rumble 2 pitch code for a frequency: logarithmic, 96 steps an octave, code 333 at 110 Hz (the
    /// console's own coding of a game's vibration value; documented by nxnative), clamped to 10 bits.
    public static func pitchCode(hertz: Double) -> UInt16 {
        guard hertz.isFinite, hertz > 0 else { return 0 }
        let c = (333 + 96 * log2(hertz / 110)).rounded()
        return UInt16(max(0, min(1023, c)))
    }

    /// The two bands of one motor as NS2 Bridge's haptics level (strength still 0…1; the encoder applies
    /// the amplitude cap).
    public static func level(_ m: Motor) -> HapticLevel {
        HapticLevel(low: m.low.amplitude, high: m.high.amplitude,
                    lowFreq: pitchCode(hertz: m.low.hertz), highFreq: pitchCode(hertz: m.high.hertz))
    }
}
