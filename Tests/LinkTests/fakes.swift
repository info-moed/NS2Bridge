// Stand-ins for the hardware side. Compiled in one module with the real sources, so these names win over the imported ones.
import CoreAudio
import CoreBluetooth
import IOKit

/// The test reads these while other threads write them.
@propertyWrapper final class Locked<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    init(wrappedValue: T) { value = wrappedValue }
    var wrappedValue: T { get { lock.withLock { value } } set { lock.withLock { value = newValue } } }
}

public enum NS2Error: Error { case notFound(String), open(String), io(String) }
public struct HIDDeviceInfo: Hashable { public let id: UInt64, productID: Int, locationID: Int, serial = "", isBluetooth = false }
public final class HIDLink {
    static var last: HIDLink!
    var onDeviceReport: (([UInt8], UInt64, UInt64) -> Void)?, onDeviceChange: ((Bool, HIDDeviceInfo) -> Void)?
    init(productIDs: [Int]) { Self.last = self }
    func start() throws {}
    func sweep() {}
    func service(for id: UInt64) -> io_service_t? { nil }
    @Locked var output: [UInt8] = []
    @discardableResult func sendOutput(_ b: [UInt8], to id: UInt64) -> IOReturn { output = b; return kIOReturnSuccess }
}
/// Remembers the report format a USB controller was told last.
public final class VendorUSB {
    @Locked static var format: UInt8 = 0
    init(productID: Int, locationID: Int? = nil) throws {}
    func close() {}
    @discardableResult func command(_ b: [UInt8]) throws -> [UInt8]? { if b[0] == 3, b[3] == 0x0A { Self.format = b[8] }; return nil }
    func readFlash(_ a: UInt32) throws -> [UInt8]? { nil }
}

public protocol CBCentralManagerDelegate {}
public protocol CBPeripheralDelegate {}
/// A Switch 2 family controller: streams the input characteristic it was subscribed to, answers each command after 5 ms.
public final class CBPeripheral: NSObject {
    public weak var delegate: BLELink?
    public var services: [CBService]?
    public var canSendWriteWithoutResponse = true
    let pid: Int, chars: [CBMutableCharacteristic]
    @Locked var led: UInt8 = 0
    @Locked var rumble: [UInt8] = []
    var on = Set<CBUUID>(), timer: DispatchSourceTimer?, q: DispatchQueue!
    init(_ pid: Int) {
        self.pid = pid
        chars = [BLELink.input05, pid == 0x2069 ? BLELink.input09 : BLELink.input0A, BLELink.command, BLELink.commandAck, pid == 0x2069 ? BLELink.rumble : BLELink.rumble03]
            .map { CBMutableCharacteristic(type: $0, properties: .notify, value: nil, permissions: []) }
    }
    func up(_ q: DispatchQueue) {
        self.q = q; timer = DispatchSource.makeTimerSource(queue: q); timer!.schedule(deadline: .now(), repeating: 0.01)
        timer!.setEventHandler { [self] in for c in chars[0...1] where on.contains(c.uuid) { say([UInt8](repeating: 0, count: 63), c) } }
        timer!.resume()
    }
    func say(_ b: [UInt8], _ c: CBMutableCharacteristic) { c.value = Data(b); delegate?.peripheral(self, didUpdateValueFor: c, error: nil) }
    public func discoverServices(_ u: [CBUUID]?) {
        let s = CBMutableService(type: u![0], primary: true); services = [s]; s.characteristics = chars; delegate?.peripheral(self, didDiscoverServices: nil)
    }
    public func discoverCharacteristics(_ u: [CBUUID]?, for s: CBService) { delegate?.peripheral(self, didDiscoverCharacteristicsFor: s, error: nil) }
    public func discoverDescriptors(for c: CBCharacteristic) {}
    public func setNotifyValue(_ v: Bool, for c: CBCharacteristic) { if v { on.insert(c.uuid) } else { on.remove(c.uuid) } }
    public func writeValue(_ d: Data, for x: CBDescriptor) {}
    public func writeValue(_ d: Data, for c: CBCharacteristic, type: CBCharacteristicWriteType) {
        let b = [UInt8](d)
        if c.uuid == chars[4].uuid { rumble = b; return }
        if b[0] == 9 { led = b[8] }
        q.asyncAfter(deadline: .now() + 0.005) { [self] in say([b[0], 1, 0, b[3], 0, 0, 0, 0], chars[3]) }
    }
}
public final class CBCentralManager: NSObject {
    static var last: CBCentralManager!
    let link: BLELink, q: DispatchQueue
    public var state = CBManagerState.poweredOn
    init(delegate: BLELink?, queue: DispatchQueue?, options: [String: Any]?) { link = delegate!; q = queue!; super.init(); Self.last = self }
    public func scanForPeripherals(withServices: [CBUUID]?, options: [String: Any]?) {}
    public func stopScan() {}
    public func connect(_ p: CBPeripheral, options: [String: Any]? = nil) { p.up(q); link.centralManager(self, didConnect: p) }
    public func cancelPeripheralConnection(_ p: CBPeripheral) { q.async { [self] in p.timer?.cancel(); link.centralManager(self, didDisconnectPeripheral: p, error: nil) } }
    /// The controller's SYNC button.
    func sync(_ p: CBPeripheral) {
        let ad = Data([0x53, 5, 1, 0, 3, 0x7E, 5, UInt8(p.pid & 0xFF), UInt8(p.pid >> 8)])
        q.async { [self] in link.centralManager(self, didDiscover: p, advertisementData: [CBAdvertisementDataManufacturerDataKey: ad], rssi: 0) }
    }
}

/// macOS's sound system with one game, process 77. Its sound arrives only while a listener runs.
enum Sound {
    nonisolated(unsafe) static var playing = false, rate = 48_000.0, refuse = false, reader: AudioDeviceIOBlock?, q: DispatchQueue?
    nonisolated(unsafe) static var made = 0, taps = 0, devices = 0, running = 0, played = 0
    static var open: [Int] { [taps, devices, running] }
    /// A deep tone in the left channel at this loudness: 0.2 s, or `long`: 6 s of it at once.
    static func play(_ loud: Float, long: Bool = false) {
        for _ in 0..<(long ? 600 : 20) {
            var pcm = (0..<1024).map { $0 % 2 == 0 ? loud * sin(2 * .pi * 60 * Float(played + $0 / 2) / 48_000) : 0 }
            played += 512
            pcm.withUnsafeMutableBytes { b in
                var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 4096, mData: b.baseAddress)), out = list, t = AudioTimeStamp()
                q?.sync { if running > 0 { reader?(&t, &list, &t, &out, &t) } }
            }
            if !long { usleep(10_000) }
        }
    }
}
func AudioObjectGetPropertyData(_ id: AudioObjectID, _ a: UnsafePointer<AudioObjectPropertyAddress>, _ n: UInt32, _ q: UnsafeRawPointer?, _ size: UnsafeMutablePointer<UInt32>, _ out: UnsafeMutableRawPointer) -> OSStatus {
    switch a.pointee.mSelector {
    case kAudioHardwarePropertyTranslatePIDToProcessObject: out.storeBytes(of: Sound.playing && q!.load(as: Int32.self) == 77 ? 5 : 0, as: UInt32.self)
    case kAudioDevicePropertyNominalSampleRate: out.storeBytes(of: Sound.rate, as: Double.self)
    case kAudioTapPropertyFormat:
        out.storeBytes(of: AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: 9, mBytesPerPacket: 8, mFramesPerPacket: 1,
                                                       mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0), as: AudioStreamBasicDescription.self)
    default: out.storeBytes(of: 1, as: UInt32.self)
    }
    return noErr
}
func AudioHardwareCreateProcessTap(_ d: CATapDescription, _ id: UnsafeMutablePointer<AudioObjectID>) -> OSStatus { Sound.taps += 1; Sound.made += 1; id.pointee = 9; return noErr }
@discardableResult func AudioHardwareDestroyProcessTap(_ id: AudioObjectID) -> OSStatus { Sound.taps -= 1; return noErr }
func AudioHardwareCreateAggregateDevice(_ d: CFDictionary, _ id: UnsafeMutablePointer<AudioObjectID>) -> OSStatus { Sound.devices += 1; id.pointee = 10; return noErr }
@discardableResult func AudioHardwareDestroyAggregateDevice(_ id: AudioObjectID) -> OSStatus { Sound.devices -= 1; return noErr }
func AudioDeviceCreateIOProcIDWithBlock(_ p: UnsafeMutablePointer<AudioDeviceIOProcID?>, _ d: AudioObjectID, _ q: DispatchQueue?, _ b: @escaping AudioDeviceIOBlock) -> OSStatus {
    p.pointee = { _, _, _, _, _, _, _ in noErr }; Sound.reader = b; Sound.q = q; return noErr
}
@discardableResult func AudioDeviceDestroyIOProcID(_ d: AudioObjectID, _ p: AudioDeviceIOProcID) -> OSStatus { Sound.reader = nil; return noErr }
func AudioDeviceStart(_ d: AudioObjectID, _ p: AudioDeviceIOProcID?) -> OSStatus { if Sound.refuse { return -1 }; Sound.running += 1; return noErr }
@discardableResult func AudioDeviceStop(_ d: AudioObjectID, _ p: AudioDeviceIOProcID?) -> OSStatus { Sound.running = max(0, Sound.running - 1); return noErr }
