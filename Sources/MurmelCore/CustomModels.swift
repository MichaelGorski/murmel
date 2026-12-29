import Foundation

/// A model that the user added: a Whisper model (ggml) for speech, or a chat model (GGUF) for texts.
public struct CustomModel: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable { case speech, text }

    public let file: URL
    public let kind: Kind
    public var id: String { file.lastPathComponent }
    public var name: String { file.deletingPathExtension().lastPathComponent }
    public var size: Int64 { Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }

    /// Looks into the file, because a name says little.
    public init?(_ file: URL) {
        guard let handle = try? FileHandle(forReadingFrom: file), let start = try? handle.read(upToCount: 4) else { return nil }
        try? handle.close()
        switch start {
        case Data("lmgg".utf8): kind = .speech
        case Data("GGUF".utf8): kind = .text
        default: return nil
        }
        self.file = file
    }
}

/// The folder with the models that the user added. The app may write there, unlike in the folder of its own models.
public struct CustomModels: Sendable {
    public enum Failure: Error, LocalizedError {
        case unknownFormat(String)
        case alreadyThere(String)
        case unusable(String, String)

        public var errorDescription: String? {
            switch self {
            case .unknownFormat(let name): "“\(name)” is neither a Whisper model in the ggml format nor a GGUF model."
            case .alreadyThere(let name): "There is already a model called “\(name)”."
            case .unusable(let name, let reason): "“\(name)” does not work in Murmel. \(reason)"
            }
        }
    }

    public let folder: URL
    public init(folder: URL = Folders.customModels) { self.folder = folder }

    public var all: [CustomModel] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey], options: .skipsHiddenFiles)) ?? [])
            .compactMap(CustomModel.init).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func file(_ id: String) -> URL { folder.appending(path: id) }

    /// Tries the file where it is and copies it only if it answers. The copy takes no room on the same disk.
    public func add(_ file: URL) async throws -> CustomModel {
        let name = file.lastPathComponent, copy = self.file(name)
        guard !name.hasPrefix("."), let model = CustomModel(file) else { throw Failure.unknownFormat(name) }
        guard !FileManager.default.fileExists(atPath: copy.path) else { throw Failure.alreadyThere(name) }
        try await Self.test(model)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Under a hidden name until it is complete. One that was cut off is replaced by the next.
        let part = folder.appending(path: ".adding")
        try? FileManager.default.removeItem(at: part)
        defer { try? FileManager.default.removeItem(at: part) }
        try FileManager.default.copyItem(at: file, to: part)
        try FileManager.default.moveItem(at: part, to: copy)
        guard let kept = CustomModel(copy) else { throw Failure.unknownFormat(name) }
        return kept
    }

    public func remove(_ model: CustomModel) throws { try FileManager.default.removeItem(at: file(model.id)) }

    private static let chatOnly = "It does not do what it is asked. Choose an “instruct” or “chat” model that answers without thinking first."

    /// One second of silence, or one short question.
    private static func test(_ model: CustomModel) async throws {
        do {
            switch model.kind {
            case .speech: _ = try await SpeechEngine(file: model.file).transcribe([Float](repeating: 0, count: SpeechEngine.sampleRate))
            case .text:
                let answer = try await TextEngine(model.file, contextTokens: 2_048).complete(system: "Answer with one word.", user: "Is water wet?", maxTokens: 256)
                // Whoever thinks aloud or only goes on writing gives more than that.
                guard (1...60).contains(answer.trimmingCharacters(in: .whitespacesAndNewlines).count) else { throw Failure.unusable(model.name, chatOnly) }
            }
        } catch let failure as Failure { throw failure
        } catch TextEngine.Failure.tooLong {
            throw Failure.unusable(model.name, chatOnly)
        } catch {
            throw Failure.unusable(model.name, error.localizedDescription)
        }
    }
}
