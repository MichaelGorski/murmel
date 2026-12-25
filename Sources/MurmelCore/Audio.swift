import AVFoundation
import CoreAudio
import Synchronization

/// Receives 16 kHz mono samples and the host time of the first one, in seconds. Called on an audio thread.
public typealias SampleHandler = @Sendable (_ samples: [Float], _ time: TimeInterval) -> Void

/// Mixes any input down to one channel and converts it to 16 kHz. Use one instance per stream.
final class Resampler: @unchecked Sendable {
    private let mono: AVAudioFormat
    private let converter: AVAudioConverter?
    private static let output = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: Double(SpeechEngine.sampleRate), channels: 1, interleaved: false)!

    init(sampleRate: Double) {
        mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
        converter = sampleRate == Self.output.sampleRate ? nil : AVAudioConverter(from: mono, to: Self.output)
    }

    func convert(_ samples: [Float]) -> [Float] {
        guard let converter, !samples.isEmpty else { return samples }
        guard let input = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(samples.count)) else { return [] }
        input.frameLength = input.frameCapacity
        samples.withUnsafeBufferPointer { input.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        let capacity = AVAudioFrameCount(Double(samples.count) * Self.output.sampleRate / mono.sampleRate) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: Self.output, frameCapacity: capacity) else { return [] }
        nonisolated(unsafe) var pending: AVAudioPCMBuffer? = input
        converter.convert(to: output, error: nil) { _, status in
            defer { pending = nil }
            status.pointee = pending == nil ? .noDataNow : .haveData
            return pending
        }
        return Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
    }

    /// The average of all channels.
    static func mixdown(_ list: UnsafePointer<AudioBufferList>) -> [Float] {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        var mix: [Float] = []
        var channels: Float = 0
        for buffer in buffers {
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self), buffer.mNumberChannels > 0 else { continue }
            let step = Int(buffer.mNumberChannels)
            let frames = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size / step
            if mix.isEmpty { mix = [Float](repeating: 0, count: frames) }
            for frame in 0..<min(frames, mix.count) {
                for channel in 0..<step { mix[frame] += data[frame * step + channel] }
            }
            channels += Float(step)
        }
        return channels > 1 ? mix.map { $0 / channels } : mix
    }
}

/// The current input device. Follows the user to another microphone while it runs.
@MainActor public final class Microphone {
    public enum Failure: Error, LocalizedError {
        case none
        public var errorDescription: String? { "No microphone found." }
    }

    private let handler: SampleHandler
    private var engine: AVAudioEngine?
    private var observer: (any NSObjectProtocol)?

    public init(_ handler: @escaping SampleHandler) {
        self.handler = handler
    }

    public func start() throws {
        stop()
        let engine = AVAudioEngine()
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.none }
        try Self.listen(to: engine.inputNode, format: format, handler: handler)
        try engine.start()
        self.engine = engine
        // Posted when the device or its format changes; the engine has stopped by then.
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { try? self?.start() }
        }
    }

    public func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    /// Not on the main actor, because the block runs on an audio thread.
    private nonisolated static func listen(to node: AVAudioInputNode, format: AVAudioFormat, handler: @escaping SampleHandler) throws {
        let resampler = Resampler(sampleRate: format.sampleRate)
        try node.installAudioTap(onBus: 0, bufferSize: 1024, format: format) { buffer, time in
            let samples = resampler.convert(buffer.withUnsafeAudioBufferList(Resampler.mixdown))
            if !samples.isEmpty { handler(samples, AVAudioTime.seconds(forHostTime: time.hostTime)) }
        }
    }
}

/// Everything the Mac plays, except Murmel itself. Without the user's permission macOS delivers silence.
@MainActor public final class SystemAudio {
    public enum Failure: Error, LocalizedError {
        case coreAudio(String, OSStatus)
        public var errorDescription: String? {
            switch self {
            case .coreAudio(let step, let code): "The Mac's sound cannot be recorded (\(step), \(code))."
            }
        }
    }

    private let handler: SampleHandler
    private let queue = DispatchQueue(label: "Murmel.SystemAudio", qos: .userInitiated)
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var procedure: AudioDeviceIOProcID?
    private var outputListener: AudioObjectPropertyListenerBlock?

    public init(_ handler: @escaping SampleHandler) {
        self.handler = handler
    }

    public func start() throws {
        try open()
        // The recording hangs on the output device, so it has to be built again when headphones connect.
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.close()
                try? self?.open()
            }
        }
        var address = CoreAudioObject.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(CoreAudioObject.system.id, &address, .main, listener)
        outputListener = listener
    }

    public func stop() {
        if let outputListener {
            var address = CoreAudioObject.address(kAudioHardwarePropertyDefaultOutputDevice)
            AudioObjectRemovePropertyListenerBlock(CoreAudioObject.system.id, &address, .main, outputListener)
        }
        outputListener = nil
        close()
    }

    private func open() throws {
        do {
            let own = CoreAudioObject.processes().filter { $0.pid == getpid() }.map(\.id)
            let description = CATapDescription(monoGlobalTapButExcludeProcesses: own)
            description.isPrivate = true
            description.muteBehavior = .unmuted
            try check("tap", AudioHardwareCreateProcessTap(description, &tap))
            guard let format: AudioStreamBasicDescription = CoreAudioObject(id: tap).value(kAudioTapPropertyFormat),
                let output: AudioObjectID = CoreAudioObject.system.value(kAudioHardwarePropertyDefaultOutputDevice),
                let outputUID = CoreAudioObject(id: output).string(kAudioDevicePropertyDeviceUID)
            else { throw Failure.coreAudio("format", kAudioHardwareUnspecifiedError) }

            let settings: [String: Any] = [
                kAudioAggregateDeviceNameKey: "Murmel", kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceMainSubDeviceKey: outputUID, kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false, kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
                kAudioAggregateDeviceTapListKey: [
                    [kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]
                ],
            ]
            try check("device", AudioHardwareCreateAggregateDevice(settings as CFDictionary, &device))
            try check("callback", Self.listen(to: device, rate: format.mSampleRate, on: queue, handler: handler, &procedure))
            try check("start", AudioDeviceStart(device, procedure))
        } catch {
            close()
            throw error
        }
    }

    private func close() {
        if let procedure {
            AudioDeviceStop(device, procedure)
            AudioDeviceDestroyIOProcID(device, procedure)
        }
        procedure = nil
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        device = AudioObjectID(kAudioObjectUnknown)
        tap = AudioObjectID(kAudioObjectUnknown)
    }

    private func check(_ step: String, _ code: OSStatus) throws {
        guard code == noErr else { throw Failure.coreAudio(step, code) }
    }

    private nonisolated static func listen(
        to device: AudioObjectID, rate: Double, on queue: DispatchQueue, handler: @escaping SampleHandler,
        _ procedure: inout AudioDeviceIOProcID?
    ) -> OSStatus {
        let resampler = Resampler(sampleRate: rate)
        return AudioDeviceCreateIOProcIDWithBlock(&procedure, device, queue) { _, input, time, _, _ in
            let samples = resampler.convert(Resampler.mixdown(input))
            if !samples.isEmpty { handler(samples, AVAudioTime.seconds(forHostTime: time.pointee.mHostTime)) }
        }
    }
}

/// Reads properties of Core Audio objects.
struct CoreAudioObject {
    static let system = CoreAudioObject(id: AudioObjectID(kAudioObjectSystemObject))
    let id: AudioObjectID

    static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    func value<Value: BitwiseCopyable>(_ selector: AudioObjectPropertySelector) -> Value? {
        var address = Self.address(selector)
        var size = UInt32(MemoryLayout<Value>.size)
        return withUnsafeTemporaryAllocation(of: Value.self, capacity: 1) { buffer in
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, buffer.baseAddress!) == noErr ? buffer[0] : nil
        }
    }

    func string(_ selector: AudioObjectPropertySelector) -> String? {
        var address = Self.address(selector)
        var size = UInt32(MemoryLayout<CFString?>.size)
        var text: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &text) == noErr else { return nil }
        return text?.takeRetainedValue() as String?
    }

    struct Process {
        let id: AudioObjectID
        let pid: pid_t
        let bundleID: String
        let usesMicrophone: Bool
        let playsSound: Bool
    }

    static func processes() -> [Process] {
        var address = Self.address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system.id, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system.id, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size).map { id in
            let object = CoreAudioObject(id: id)
            let input: UInt32? = object.value(kAudioProcessPropertyIsRunningInput)
            let output: UInt32? = object.value(kAudioProcessPropertyIsRunningOutput)
            return Process(
                id: id, pid: object.value(kAudioProcessPropertyPID) ?? -1,
                bundleID: object.string(kAudioProcessPropertyBundleID) ?? "",
                usesMicrophone: input == 1, playsSound: output == 1)
        }
    }
}
