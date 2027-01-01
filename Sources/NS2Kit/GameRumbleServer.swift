import Foundation

/// Receives rumble requests from games running with ns2rumble.dylib (UDP 127.0.0.1:26761)
/// and hands them to `onRumble` (the hub routes each one to the right controller). In the other direction it
/// streams Bluetooth controllers to every running helper (`sendVirtual`), which presents them as SDL gamepads,
/// and every controller to helpers inside Switch games (nxnative's engine, `sendSwitch`), whose vibration
/// comes back through `onSwitchVibration`.
public final class GameRumbleServer: @unchecked Sendable {
    public static let port: UInt16 = 26761

    public struct Event: Sendable {
        public var low: Double       // 0…1 (SDL low_frequency_rumble)
        public var high: Double      // 0…1 (SDL high_frequency_rumble)
        public var durationMs: UInt32
        public var productID: Int      // 0 if the helper is older than the product-ID field
        public var deviceID: UInt64 = 0 // IORegistry entry ID of the device, if the sender knows it
        public var rank: Int = -1       // position among the game's controllers of this kind, -1 = unknown
    }


    /// Called on the listener's own high-priority queue for every rumble request (not the main thread).
    public var onRumble: ((Event) -> Void)?
    /// Called on the main queue.
    public var onHello: ((_ pid: Int32, _ sdlMajor: Int) -> Void)?
    /// A game opened a Nintendo controller: which SDL driver it got. Called on the main queue.
    public var onDriver: ((DriverReport) -> Void)?

    public struct DriverReport: Sendable, Equatable {
        public var pid: Int32
        public var productID: Int
        public var driver: UInt8          // SDL GUID byte 14: 'h' = SDL's HIDAPI driver, 0 = IOKit
        public var sdlMajor: Int
        public var usesSDLDriver: Bool { driver == UInt8(ascii: "h") }
        /// The helper's virtual gamepad (a Bluetooth controller).
        public var isVirtual: Bool { driver == UInt8(ascii: "v") }
        /// The NSO N64 controller reads garbage without SDL's own driver.
        public var isProblem: Bool { productID == ClassicDevice.n64 && !usesSDLDriver }
    }
    public var onEvent: ((Event) -> Void)?
    /// A Switch game's vibration for one player (helper inside nxnative's engine). Called on the listener's queue.
    public var onSwitchVibration: ((SwitchVibration) -> Void)?

    private let queue = DispatchQueue(label: "ns2.game-rumble", qos: .userInteractive)
    private var fd: Int32 = -1
    private var source: DispatchSourceRead?
    /// Helpers that said hello or kept alive in the last 3 s: port → last seen (all on 127.0.0.1).
    private let helpersLock = NSLock()
    private var helpers: [UInt16: Date] = [:]
    /// Helpers inside Switch games (keep-alive flag bit 0): port → last seen.
    private var switchHelpers: [UInt16: Date] = [:]
    private var gamesSeen: [Int32: Date] = [:]

    /// Games with the helper running right now.
    public var helperCount: Int { helpersLock.withLock { helpers.values.filter { -$0.timeIntervalSinceNow < 3 }.count } }
    /// The processes of all of them, Switch games too.
    public var games: [Int32] {
        helpersLock.withLock { gamesSeen = gamesSeen.filter { -$0.value.timeIntervalSinceNow < 3 }; return Array(gamesSeen.keys) }
    }
    /// Switch games (nxnative) with the helper running right now.
    public var switchHelperCount: Int {
        helpersLock.withLock { switchHelpers.values.filter { -$0.timeIntervalSinceNow < 3 }.count }
    }

    /// Send every controller's current state to the helpers inside Switch games (any thread).
    public func sendSwitch(_ pads: [SwitchPad]) {
        let ports: [UInt16] = helpersLock.withLock {
            switchHelpers = switchHelpers.filter { -$0.value.timeIntervalSinceNow < 3 }
            return Array(switchHelpers.keys)
        }
        guard !ports.isEmpty else { return }
        send(SwitchPad.packet(pads), to: ports)
    }

    /// Send the Bluetooth controllers' current state to every running helper (any thread).
    public func sendVirtual(_ pads: [VirtualGamepad]) {
        let ports: [UInt16] = helpersLock.withLock {
            helpers = helpers.filter { -$0.value.timeIntervalSinceNow < 3 }
            return Array(helpers.keys)
        }
        guard !ports.isEmpty else { return }
        send(VirtualGamepad.packet(pads), to: ports)
    }

    private func send(_ packet: [UInt8], to ports: [UInt16]) {
        guard fd >= 0 else { return }
        for port in ports {
            var addr = sockaddr_in()
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian
            addr.sin_addr.s_addr = inet_addr("127.0.0.1")
            _ = packet.withUnsafeBytes { b in
                withUnsafePointer(to: &addr) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        sendto(fd, b.baseAddress, b.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
        }
    }

    public init() {}

    public func start() throws {
        fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { throw NS2Error.open("UDP socket") }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = Self.port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard ok == 0 else { close(fd); fd = -1; throw NS2Error.open("port \(Self.port) is in use") }
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        src.setEventHandler { [weak self] in self?.receive() }
        source = src
        src.resume()
    }

    private func receive() {
        var buf = [UInt8](repeating: 0, count: 64)
        var from = sockaddr_in()
        var fromLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let n = withUnsafeMutablePointer(to: &from) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buf, buf.count, 0, $0, &fromLen) }
        }
        guard n >= 8 else { return }
        let magic = String(bytes: buf[0..<4], encoding: .ascii)
        func u16(_ o: Int) -> UInt16 { UInt16(buf[o]) | UInt16(buf[o + 1]) << 8 }
        func u32(_ o: Int) -> UInt32 { UInt32(buf[o]) | UInt32(buf[o + 1]) << 8 | UInt32(buf[o + 2]) << 16 | UInt32(buf[o + 3]) << 24 }

        if magic == "NS2B", n >= 12 {
            let r = DriverReport(pid: Int32(bitPattern: u32(4)), productID: Int(u16(8)), driver: buf[10], sdlMajor: Int(buf[11]))
            DispatchQueue.main.async { self.onDriver?(r) }
        } else if magic == "NS2K" {                            // helper keep-alive (it wants Bluetooth gamepads)
            let port = UInt16(bigEndian: from.sin_port)
            let switchGame = n >= 9 && buf[8] & 1 != 0          // inside a Switch game: it wants every controller
            helpersLock.withLock {
                if switchGame { switchHelpers[port] = Date() } else { helpers[port] = Date() }
                gamesSeen[Int32(bitPattern: u32(4))] = Date()
            }
        } else if magic == "NS2Q", let v = SwitchVibration.parse(Array(buf[0..<n])) {
            onSwitchVibration?(v)
        } else if magic == "NS2H" {
            let port = UInt16(bigEndian: from.sin_port)
            helpersLock.withLock { helpers[port] = Date() }
            let pid = Int32(bitPattern: u32(4))
            let sdl = n >= 9 ? Int(buf[8]) : 2
            DispatchQueue.main.async { self.onHello?(pid, sdl) }
        } else if magic == "NS2R", n >= 12 {
            let e = Event(low: Double(u16(4)) / 65535, high: Double(u16(6)) / 65535, durationMs: u32(8),
                          productID: n >= 14 ? Int(u16(12)) : 0,
                          deviceID: n >= 22 ? UInt64(u32(14)) | UInt64(u32(18)) << 32 : 0,
                          rank: n >= 23 && buf[22] != 0xFF ? Int(buf[22]) : -1)
            onRumble?(e)                                         // straight to the controller
            DispatchQueue.main.async { self.onEvent?(e) }        // UI bookkeeping only
        }
    }
}
