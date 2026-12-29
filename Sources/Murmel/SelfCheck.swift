import Darwin
import Foundation
import MurmelCore

/// `Murmel --check < speech.pcm` proves inside the sandbox that the models run and that the network does not.
/// With `--check-meeting`, the samples are the other side of a call and go through everything that follows a meeting.
/// `--check-model <file>` adds a Whisper or chat model as the settings do, dictates with it and removes it again.
/// Reads 16 kHz mono 16 bit samples and exits with 1 when something is wrong.
@MainActor enum SelfCheck {
    enum Subject { case dictation, meeting, model(URL) }

    private static var failed = false

    private static func report(_ name: String, _ ok: Bool, _ detail: String) {
        print("\(ok ? "ok  " : "FAIL") \(name): \(detail)")
        if !ok { failed = true }
    }

    static func run(_ subject: Subject) async -> Never {
        let isSandboxed = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
        report("sandbox", isSandboxed, isSandboxed ? "on" : "off")
        for (name, address, port) in [("internet", "1.1.1.1", 443), ("this Mac", "127.0.0.1", 80)] {
            let code = connect(address, UInt16(port))
            report("network, \(name)", code == EPERM, code == 0 ? "connected" : String(cString: strerror(code)))
        }
        do {
            let test = Folders.library.appending(path: ".check-\(UUID())")
            try FileManager.default.createDirectory(at: Folders.library, withIntermediateDirectories: true)
            try Data("ok".utf8).write(to: test)
            try FileManager.default.removeItem(at: test)
            report("library", true, "\(Folders.library.path) can be written")
        } catch {
            report("library", false, error.localizedDescription)
        }
        do {
            let sound = FileHandle.standardInput.readDataToEndOfFile()
            switch subject {
            case .dictation: try await checkDictation(sound, Preferences.shared.speechModel)
            case .meeting: try await checkMeeting(sound)
            case .model(let file): try await checkModel(file, sound)
            }
        } catch {
            report("models", false, error.localizedDescription)
        }
        exit(failed ? 1 : 0)
    }

    private static func checkModel(_ file: URL, _ sound: Data) async throws {
        let store = CustomModels(), start = ContinuousClock.now
        let model = try await store.add(file)
        defer { try? store.remove(model) }
        report("added", store.all.contains(model), "\(model.name) for \(model.kind) after \(ContinuousClock.now - start)")
        switch model.kind {
        case .speech: try await checkDictation(sound, .custom(model.id))
        case .text:
            let raw = "um can we meet on Tuesday no wait on Thursday", text = await Cleanup.run(raw, on: try TextEngine(model.file))
            report("cleanup", text != raw, "\(raw) -> \(text)")
        }
    }

    private static func checkDictation(_ sound: Data, _ model: SpeechEngine.Model) async throws {
        let engines = Engines()
        var start = ContinuousClock.now
        try await engines.warmUp(model)
        report("models", true, "\(model.name) ready after \(ContinuousClock.now - start)")
        guard !sound.isEmpty else { return }
        start = .now
        let raw = try await engines.speech(model).transcribe(WaveFile.samples(pcm: sound))
        let text = await Cleanup.run(raw, on: try await engines.cleanup())
        report("dictation", !text.isEmpty, "\(ContinuousClock.now - start) \(raw) -> \(text)")
    }

    private static func checkMeeting(_ sound: Data) async throws {
        let library = FileManager.default.temporaryDirectory.appending(path: "check-\(UUID())", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: library) }
        func record() throws -> Meeting {
            let meeting = try Meeting.create(MeetingInfo(title: "", start: .now, end: .now), in: library)
            try sound.write(to: meeting.recording(.others))
            return meeting
        }

        let first = try record()
        let model = Preferences.shared.meetingModel
        var start = ContinuousClock.now
        try await MeetingProcessor.transcribe(first, owner: "Me", library: library, speech: { try await SpeechEngine(model) }) { _ in }
        let speakers = first.transcript?.speakers ?? []
        report("transcript", !speakers.isEmpty, "\(model.name), \(ContinuousClock.now - start), \(speakers.count) speakers, \(first.transcript?.turns.count ?? 0) turns")

        try MeetingProcessor.storeSound(first, keep: true) { _ in }
        let size = (try? first.audio.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        report("sound", size > 0 && !first.needsTranscript, "\(size / 1000) kB instead of \(sound.count / 1000) kB")

        // A voice that got a name is recognised in the next meeting.
        try first.rename(speakers.first?.id ?? 1, to: "Known Voice", library: library)
        let second = try record()
        try await MeetingProcessor.transcribe(second, owner: "Me", library: library, speech: { try await SpeechEngine(model) }) { _ in }
        let guesses = second.transcript?.speakers.compactMap { $0.guess?.source == .voice ? $0.guess?.name : nil } ?? []
        report("known voice", guesses == ["Known Voice"], guesses.formatted())

        start = .now
        try await MeetingProcessor.summarize(first, model: Preferences.shared.writingFile) { _ in }
        report("summary", first.summary != nil, "\(ContinuousClock.now - start), title: \(first.info?.title ?? "")")
        if let transcript = first.transcript, let summary = first.summary { print(summary.markdown(transcript)) }
    }

    /// 0 when the connection was possible, otherwise the error number.
    private static func connect(_ host: String, _ port: UInt16) -> Int32 {
        let handle = socket(AF_INET, SOCK_STREAM, 0)
        guard handle >= 0 else { return errno }
        defer { close(handle) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        inet_pton(AF_INET, host, &address.sin_addr)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(handle, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0 ? 0 : errno
    }
}
