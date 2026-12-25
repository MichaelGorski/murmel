import Foundation

/// Voices the user has given a name to, so that Murmel recognises them in the next meeting. Stays on this Mac.
public struct VoiceBook: Codable, Sendable, Equatable {
    public struct Voice: Codable, Sendable, Equatable {
        public let name: String
        public var prints: [[Float]]
    }

    public private(set) var voices: [Voice] = []

    /// From this likeness on, a voice is offered as a guess. In the benchmark the same voice reached 0.95 and different
    /// voices stayed below 0.64; other microphones and rooms make the same voice less alike.
    static let threshold: Float = 0.72
    private static let printsPerVoice = 5

    /// 1 for the same voice, about 0 for unrelated ones.
    static func likeness(_ a: [Float], _ b: [Float]) -> Float { zip(a, b).reduce(0) { $0 + $1.0 * $1.1 } }

    public init() {}

    /// Empty when there is no book yet. Throws when it cannot be read, so that nobody saves an empty one over it.
    public static func load(from folder: URL = Folders.library) throws -> VoiceBook {
        let file = folder.appending(path: "voices.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return VoiceBook() }
        return try JSON.decoder.decode(VoiceBook.self, from: Data(contentsOf: file))
    }

    public func save(to folder: URL = Folders.library) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSON.line.encode(self).write(to: folder.appending(path: "voices.json"), options: .atomic)
    }

    public mutating func learn(_ name: String, print: [Float]) {
        // After a correction, the voice must not keep its wrong name.
        for index in voices.indices { voices[index].prints.removeAll { $0 == print } }
        voices.removeAll { $0.prints.isEmpty }
        if let index = voices.firstIndex(where: { $0.name == name }) {
            voices[index].prints = Array((voices[index].prints + [print]).suffix(Self.printsPerVoice))
        } else {
            voices.append(Voice(name: name, prints: [print]))
        }
    }

    /// Gives every voice at most one name and every name to at most one voice, the closest pairs first.
    public func names(for prints: [Int: [Float]], except excluded: String? = nil) -> [Int: String] {
        var pairs: [(speaker: Int, name: String, likeness: Float)] = []
        for (speaker, print) in prints {
            for voice in voices where voice.name != excluded {
                let likeness = voice.prints.map { Self.likeness($0, print) }.max() ?? 0
                if likeness >= Self.threshold { pairs.append((speaker, voice.name, likeness)) }
            }
        }
        var names: [Int: String] = [:]
        for pair in pairs.sorted(by: { ($0.likeness, $1.speaker) > ($1.likeness, $0.speaker) })
        where names[pair.speaker] == nil && !names.values.contains(pair.name) {
            names[pair.speaker] = pair.name
        }
        return names
    }
}
