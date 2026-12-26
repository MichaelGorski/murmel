import CoreAudio
import Foundation

/// The sounds of a dictation, made of plain sine waves.
public enum Chime: CaseIterable, Sendable {
    case start, stop, cancel

    /// Frequencies in Hertz, one after the other.
    private var notes: [Double] {
        switch self {
        case .start: [587.33, 880]
        case .stop: [880, 587.33]
        case .cancel: [440, 349.23]
        }
    }
    private static let noteLength = 0.07

    /// 16 kHz, quiet, with soft edges.
    public var samples: [Float] {
        let rate = Double(SpeechEngine.sampleRate), count = Int(Self.noteLength * rate)
        return notes.flatMap { frequency in
            (0..<count).map { index in
                let time = Double(index) / rate, share = Double(index) / Double(count - 1)
                // Rises quickly and fades out like a tapped glass.
                let envelope = min(1, share * 12) * pow(1 - share, 1.6)
                return Float(0.22 * envelope * (sin(2 * .pi * frequency * time) + 0.25 * sin(4 * .pi * frequency * time)) / 1.25)
            }
        }
    }

    public var wave: Data { WaveFile.data(samples) }
}

/// The volume of the Mac.
public enum Loudspeaker {
    /// Turns the sound off. Returns nil when it was off already or cannot be turned off; then nothing has to be put back.
    public static func mute() -> AudioObjectID? {
        guard let device: AudioObjectID = CoreAudioObject.system.value(kAudioHardwarePropertyDefaultOutputDevice), isMuted(device) == false,
            setMuted(true, device) else { return nil }
        return device
    }

    public static func unmute(_ device: AudioObjectID) { _ = setMuted(false, device) }

    private static func address() -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    }

    private static func isMuted(_ device: AudioObjectID) -> Bool? {
        var address = address(), value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr ? value != 0 : nil
    }

    private static func setMuted(_ isMuted: Bool, _ device: AudioObjectID) -> Bool {
        var address = address(), value: UInt32 = isMuted ? 1 : 0
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }
}

/// A microphone the user can choose.
public struct InputDevice: Sendable, Identifiable, Hashable {
    /// Stays the same when the device is connected again.
    public let id: String
    public let name: String

    public static func all() -> [InputDevice] {
        ids().compactMap { device in
            guard hasInput(device), let id = CoreAudioObject(id: device).string(kAudioDevicePropertyDeviceUID),
                let name = CoreAudioObject(id: device).string(kAudioObjectPropertyName) else { return nil }
            // Made by apps for their own use, for example by Murmel for the sound of the Mac.
            let kind: UInt32 = CoreAudioObject(id: device).value(kAudioDevicePropertyTransportType) ?? 0
            return kind == kAudioDeviceTransportTypeAggregate ? nil : InputDevice(id: id, name: name)
        }
    }

    static func device(_ id: String) -> AudioObjectID? { ids().first { CoreAudioObject(id: $0).string(kAudioDevicePropertyDeviceUID) == id && hasInput($0) } }

    private static func ids() -> [AudioObjectID] {
        var address = CoreAudioObject.address(kAudioHardwarePropertyDevices), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(CoreAudioObject.system.id, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(CoreAudioObject.system.id, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func hasInput(_ device: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr && size > 0
    }
}
