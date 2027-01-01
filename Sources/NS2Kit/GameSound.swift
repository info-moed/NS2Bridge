import CoreAudio
import Foundation
import os

private let soundLog = Logger(subsystem: "local.ns2bridge", category: "sound")

/// One sound channel as vibration: the bass plays the low band, everything above it the high band. Only what stands
/// out from the last seconds counts, so steady music fades and hits are felt.
/// shortcut: the numbers were chosen on paper, tune them once someone has felt them in a few games.
struct SoundToVibration {
    private var bass = 0.0, bass2 = 0.0, above = 0.0                          // one-pole filters, split at 150 Hz
    private var energy = (low: 0.0, high: 0.0), frames = 0
    private var average = (low: 0.0, high: 0.0), out = (low: 0.0, high: 0.0), loudest = 0.0

    /// The strength after `count` more samples; it changes every 10 ms.
    mutating func level(_ samples: UnsafePointer<Float>, count: Int, stride: Int, rate: Double) -> HapticLevel {
        let k = 1 - exp(-2 * .pi * 150 / rate)
        for i in 0..<count {
            let v = Double(samples[i * stride])
            guard v.isFinite else { continue }                                // it would stay in the filters for ever
            bass += (v - bass) * k
            bass2 += (bass - bass2) * k
            above += (v - bass - above) * k
            energy.low += bass2 * bass2
            energy.high += (v - bass - above) * (v - bass - above)
        }
        frames += count
        let seconds = Double(frames) / rate
        if seconds >= 0.01 {
            let low = sqrt(energy.low / Double(frames)), high = sqrt(energy.high / Double(frames))
            loudest = max(low, high, 0.02, loudest * exp(-seconds / 15))      // a quiet game counts as much; 0.02: silence
            let full = loudest
            func follow(_ now: Double, _ average: inout Double, _ out: inout Double) {
                out = max(min(1, (now - 1.25 * average) / full), out * exp(-seconds / 0.08))
                average += (now - average) * min(1, seconds / 1.5)
            }
            follow(low, &average.low, &out.low)
            follow(high, &average.high, &out.high)
            energy = (0, 0); frames = 0
        }
        return HapticLevel(low: out.low < 0.05 ? 0 : out.low, high: out.high < 0.05 ? 0 : 0.6 * out.high)
    }
}

/// Listens to the sound of running games and reports it as vibration. Nothing is kept. macOS asks the user once, and
/// delivers silence without a word if they said no.
public final class GameSound: @unchecked Sendable {
    /// About 100 times a second while a game plays. Called on the audio queue.
    public var onLevels: ((_ left: HapticLevel, _ right: HapticLevel) -> Void)?
    /// nil: not listening. false: nothing but silence so far.
    public var heard: Bool? { lock.withLock { _heard } }

    private let lock = NSLock()
    private var _heard: Bool?
    private let queue = DispatchQueue(label: "ns2.game-sound")
    private let audio = DispatchQueue(label: "ns2.game-sound.audio", qos: .userInteractive)
    private static let system = AudioObjectID(kAudioObjectSystemObject), none = AudioObjectID(kAudioObjectUnknown)
    private var tap = none, device = none, reader: AudioDeviceIOProcID?
    private var source: [UInt32] = []                       // what the tap was made for: games, output device, its rate
    private var started: TimeInterval = 0, patience = 0.0
    var firstPause = 2.0                                    // the tests shorten it
    private var left = SoundToVibration(), right = SoundToVibration()      // only the reader uses them while one runs

    public init() {}

    /// Listen to these games (process IDs, maybe twice the same), or stop with none. Call it about twice a second: a
    /// game opens its sound later than its window, and a tap goes silent when the output device changes.
    public func listen(to games: [Int32]) {
        queue.async { [self] in
            let playing = Set(games).map { Self.read(Self.system, kAudioHardwarePropertyTranslatePIDToProcessObject, $0, Self.none) }
                .filter { $0 != Self.none }.sorted()
            var now: [UInt32] = []
            if !playing.isEmpty {
                let output = Self.read(Self.system, kAudioHardwarePropertyDefaultOutputDevice, 0, Self.none)
                now = playing + [output, UInt32(Self.read(output, kAudioDevicePropertyNominalSampleRate, 0, 0.0))]
            }
            // Refused, or only silence so far (the user may allow it just now): start over after 2, 4, 8 … seconds.
            let uptime = ProcessInfo.processInfo.systemUptime
            guard now != source || !now.isEmpty && heard != true && uptime - started > patience else { return }
            patience = now == source ? patience * 2 : firstPause
            stop()
            source = now; started = uptime
            // With another output the averages stay, or music that plays on would count as a hit.
            if playing.isEmpty { left = SoundToVibration(); right = SoundToVibration() } else { start(playing) }
        }
    }

    /// Bring up macOS's question now, not in the middle of a game: listens to nobody until the next `listen(to:)`.
    public func askForPermission() {
        queue.async { [self] in
            guard source.isEmpty else { return }
            source = [Self.none]
            start([])
        }
    }

    private func start(_ games: [AudioObjectID]) {
        let sound = CATapDescription(stereoMixdownOfProcesses: games)
        sound.isPrivate = true
        var status = AudioHardwareCreateProcessTap(sound, &tap)
        let format = Self.read(tap, kAudioTapPropertyFormat, 0, AudioStreamBasicDescription())
        if status == noErr, format.mBitsPerChannel != 32 || format.mFormatFlags & kAudioFormatFlagIsFloat == 0 || format.mSampleRate < 8000 {
            status = kAudioDeviceUnsupportedFormatError
        }
        if status == noErr {
            // The tap alone: with Bluetooth headphones in the same device it would run up to 400 ms late.
            let parts: [String: Any] = [kAudioAggregateDeviceNameKey: "NS2 Bridge", kAudioAggregateDeviceUIDKey: UUID().uuidString,
                                        kAudioAggregateDeviceIsPrivateKey: true,
                                        kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: sound.uuid.uuidString]]]
            status = AudioHardwareCreateAggregateDevice(parts as CFDictionary, &device)
        }
        if status == noErr {
            status = AudioDeviceCreateIOProcIDWithBlock(&reader, device, audio) { [weak self] _, input, _, _, _ in
                let b = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
                guard let self, let first = b.first, let l = first.mData?.assumingMemoryBound(to: Float.self) else { return }
                let channels = max(1, Int(first.mNumberChannels)), count = Int(first.mDataByteSize) / 4 / channels
                let r = channels > 1 ? l + 1 : b.count > 1 ? b[1].mData?.assumingMemoryBound(to: Float.self) ?? l : l
                if count > 0, l[0] != 0 || r[(count - 1) * channels] != 0 { self.lock.withLock { self._heard = true } }
                self.onLevels?(self.left.level(l, count: count, stride: channels, rate: format.mSampleRate),
                               self.right.level(r, count: count, stride: channels, rate: format.mSampleRate))
            }
        }
        if status == noErr { lock.withLock { _heard = games.isEmpty ? nil : false }; status = AudioDeviceStart(device, reader) }
        soundLog.notice("listening to \(games.count) game(s), \(format.mSampleRate) Hz: \(status == noErr ? "started" : "error \(status)", privacy: .public)")
        if status != noErr { stop() }
    }

    private func stop() {
        if let reader { AudioDeviceStop(device, reader); AudioDeviceDestroyIOProcID(device, reader) }
        if device != Self.none { AudioHardwareDestroyAggregateDevice(device) }
        if tap != Self.none { AudioHardwareDestroyProcessTap(tap) }
        reader = nil; device = Self.none; tap = Self.none
        audio.sync {}                                       // a block that was on its way
        lock.withLock { _heard = nil }
    }

    /// One property; `game` is the process ID some of them ask for.
    private static func read<T: BitwiseCopyable>(_ object: AudioObjectID, _ property: AudioObjectPropertySelector, _ game: Int32, _ fallback: T) -> T {
        var address = AudioObjectPropertyAddress(mSelector: property, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value = fallback, size = UInt32(MemoryLayout<T>.size), game = game
        return AudioObjectGetPropertyData(object, &address, game == 0 ? 0 : 4, &game, &size, &value) == noErr ? value : fallback
    }
}
