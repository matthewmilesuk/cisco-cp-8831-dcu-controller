import AudioToolbox
import CoreAudio
import Foundation

/// The Mac's volume and microphone. Neither needs a permission, as nothing is recorded.
@MainActor @Observable
final class Sound {
    private(set) var volume: Double?        // nil: this output has no volume to change, like many monitors
    private(set) var isMicMuted = false
    private(set) var hasMic = false

    @ObservationIgnored private var mic: AudioObjectID = 0
    /// The level to put back on microphones that can only be muted by turning them down
    @ObservationIgnored private var levels = UserDefaults.standard.dictionary(forKey: "micLevels") as? [String: Double] ?? [:] {
        didSet { UserDefaults.standard.set(levels, forKey: "micLevels") }
    }

    init() { update() }

    /// Look again, as other apps and the Mac's own keys change these too
    func update() {
        let output = device(kAudioHardwarePropertyDefaultOutputDevice)
        let level = output.flatMap { settable($0, volumeOf(output: true)) ? get($0, volumeOf(output: true), Float32(0)) : nil }
        let silent = output.map { get($0, muteOf(output: true), UInt32(0)) == 1 } ?? false
        // Only when it differs, so views are not redrawn every second
        let heard = silent ? 0 : level.map(Double.init)
        if volume != heard { volume = heard }

        let now = device(kAudioHardwarePropertyDefaultInputDevice) ?? 0
        let changed = mic != 0 && now != mic
        let wasMuted = isMicMuted
        mic = now
        if hasMic != (now != 0) { hasMic = now != 0 }
        checkMic()
        // You muted, then plugged in a headset. It should not be live.
        if changed, wasMuted, !isMicMuted, now != 0 { _ = setMicMuted(true) }
    }

    /// Muted is shown as 0, but the Mac still knows the level it was at
    func setVolume(_ new: Double) {
        guard let output = device(kAudioHardwarePropertyDefaultOutputDevice), volume != nil else { return }
        put(output, volumeOf(output: true), Float32(min(max(new, 0), 1)))
        if new > 0 { unmute(output) }
        update()
    }

    /// Like the Mac's own keys: a sixteenth at a time, and up from mute brings back the old level
    func step(up: Bool) {
        guard let output = device(kAudioHardwarePropertyDefaultOutputDevice), let shown = volume else { return }
        let level = Double(get(output, volumeOf(output: true), Float32(0)) ?? 0)
        if shown == 0, level > 0 {
            if up { unmute(output) }
            return update()
        }
        setVolume(((level + (up ? 1 : -1) / 16) * 16).rounded() / 16)
    }

    private func unmute(_ output: AudioObjectID) {
        if settable(output, muteOf(output: true)) { put(output, muteOf(output: true), UInt32(0)) }
    }

    /// False if this microphone would not do it. Always check, as "muted" has to be true.
    func setMicMuted(_ muted: Bool) -> Bool {
        guard mic != 0 else { return false }
        let mute = muteOf(output: false), level = volumeOf(output: false)
        if settable(mic, mute) {
            put(mic, mute, UInt32(muted ? 1 : 0))
        } else if settable(mic, level) {
            let id = name(of: mic)
            if muted {
                if let now = get(mic, level, Float32(0)), now > 0 { levels[id] = Double(now) }
                put(mic, level, Float32(0))
            } else {
                put(mic, level, Float32(levels[id] ?? 0.75))
            }
        }
        checkMic()
        return isMicMuted == muted
    }

    #if DEBUG
    /// Exactly how the speaker is, to put it back
    var speaker: (level: Float32, mute: UInt32)? {
        get { device(kAudioHardwarePropertyDefaultOutputDevice).map { (self.get($0, volumeOf(output: true), Float32(0)) ?? 0, self.get($0, muteOf(output: true), UInt32(0)) ?? 0) } }
        set {
            guard let newValue, let output = device(kAudioHardwarePropertyDefaultOutputDevice) else { return }
            put(output, volumeOf(output: true), newValue.level)
            put(output, muteOf(output: true), newValue.mute)
            update()
        }
    }
    /// Whether any app is listening
    var micInUse: Bool { self.get(mic, Address(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), UInt32(0)) != 0 }
    #endif

    private func checkMic() {
        let muted = readMicMuted()
        if isMicMuted != muted { isMicMuted = muted }
    }

    private func readMicMuted() -> Bool {
        guard mic != 0 else { return false }
        if settable(mic, muteOf(output: false)) { return get(mic, muteOf(output: false), UInt32(0)) == 1 }
        return settable(mic, volumeOf(output: false)) && get(mic, volumeOf(output: false), Float32(1)) == 0
    }

    // MARK: Core Audio

    private typealias Address = AudioObjectPropertyAddress
    private func volumeOf(output: Bool) -> Address {
        Address(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, mScope: output ? kAudioDevicePropertyScopeOutput : kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
    }
    private func muteOf(output: Bool) -> Address {
        Address(mSelector: kAudioDevicePropertyMute, mScope: output ? kAudioDevicePropertyScopeOutput : kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
    }
    private func device(_ which: AudioObjectPropertySelector) -> AudioObjectID? {
        let id = get(AudioObjectID(kAudioObjectSystemObject), Address(mSelector: which, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), AudioObjectID(0))
        return id == 0 ? nil : id
    }
    private func name(of device: AudioObjectID) -> String {
        var address = Address(mSelector: kAudioDevicePropertyDeviceUID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var text: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &text) == noErr else { return "" }
        return text?.takeRetainedValue() as String? ?? ""
    }
    private func settable(_ id: AudioObjectID, _ address: Address) -> Bool {
        var address = address, answer = DarwinBoolean(false)
        return AudioObjectHasProperty(id, &address) && AudioObjectIsPropertySettable(id, &address, &answer) == noErr && answer.boolValue
    }
    private func get<T: BitwiseCopyable>(_ id: AudioObjectID, _ address: Address, _ start: T) -> T? {
        var address = address, value = start, size = UInt32(MemoryLayout<T>.size)
        guard AudioObjectHasProperty(id, &address), AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }
    private func put<T: BitwiseCopyable>(_ id: AudioObjectID, _ address: Address, _ value: T) {
        var address = address, value = value
        AudioObjectSetPropertyData(id, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value)
    }
}
