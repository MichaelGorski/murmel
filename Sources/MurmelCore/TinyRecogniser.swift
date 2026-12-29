import Accelerate
import Foundation
import TinyASR

/// Telegram's TinyASR. Every model knows only some languages, and a fourth, tiny one hears which language is spoken.
/// Runs on the processor and belongs to one actor, because the library allows only one call at a time.
final class TinyRecogniser {
    /// The languages Murmel listens for, and the model that knows each of them.
    private static let packs = [("de", "fr-de.tzf"), ("en", "en-es-it-pt.tzf")]

    private var models: [String: OpaquePointer] = [:]
    private var listener: OpaquePointer?
    /// The places of the languages among all that the listener knows.
    private var places: [String: Int] = [:]
    /// Of the last clear speech. A lone "Ja" is too short to tell the language.
    private var language = packs[0].0

    init(folder: URL) throws {
        let voice = folder.appending(path: "silero_vad.onnx")
        for (language, file) in Self.packs {
            var reason = [CChar](repeating: 0, count: 512)
            guard let model = tinyasr_load_file(folder.appending(path: file).path, voice.path, &reason, reason.count) else {
                throw SpeechEngine.Failure.modelBroken(file, Self.text(reason))
            }
            tinyasr_set_threads(model, Self.threads)
            models[language] = model
        }
        let file = folder.appending(path: "tinylid.bin")
        listener = Self.with(try Data(contentsOf: file)) { tinylid_load($0, $1) }
        guard listener != nil else { throw SpeechEngine.Failure.modelBroken(file.lastPathComponent, "") }
        _ = Self.with(try Data(contentsOf: voice)) { tinylid_set_vad(listener, $0, $1) }
        tinylid_set_threads(listener, Self.threads)
        for place in 0..<tinylid_num_languages(listener) {
            if let code = tinylid_language(listener, place) { places[String(cString: code)] = Int(place) }
        }
    }

    deinit {
        models.values.forEach { tinyasr_free($0) }
        tinylid_free(listener)
    }

    /// Every word with its time. Between two pauses the language can change.
    func words(_ samples: [Float]) throws -> [Word] {
        language = Self.language(after: language, heard: likelihoods(samples))
        let pieces = Self.pieces(samples)
        guard pieces.count > 1 else { return try words(samples, in: language) }
        var runs: [(language: String, range: Range<Int>)] = []
        for piece in pieces {
            language = Self.language(after: language, heard: likelihoods(Array(samples[piece])))
            if let last = runs.last, last.language == language {
                runs[runs.count - 1].range = last.range.lowerBound..<piece.upperBound
            } else {
                runs.append((language, piece))
            }
        }
        return try runs.flatMap { run in
            let start = Double(run.range.lowerBound) / Double(SpeechEngine.sampleRate)
            return try words(Array(samples[run.range]), in: run.language).map { Word($0.text, $0.start + start, $0.end + start) }
        }
    }

    private func words(_ samples: [Float], in language: String) throws -> [Word] {
        var reason = [CChar](repeating: 0, count: 512)
        guard let run = tinyasr_file_new(models[language], language, 0, &reason, reason.count) else {
            throw SpeechEngine.Failure.modelBroken(language, Self.text(reason))
        }
        defer { tinyasr_file_free(run) }
        tinyasr_file_push(run, samples, samples.count)
        // The sound of a dictation stops with the last word, and the model would write "..." for a sentence cut off.
        let silence = [Float](repeating: 0, count: 3 * SpeechEngine.sampleRate)
        tinyasr_file_push(run, silence, silence.count)
        tinyasr_file_finish(run)
        var words: [Word] = []
        while let piece = tinyasr_file_next(run) {
            for heard in try JSONDecoder().decode([Heard].self, from: Data(String(cString: piece).utf8)) {
                if heard.join == true, let last = words.indices.last {
                    words[last].text += heard.text
                    words[last].end = heard.end
                } else {
                    words.append(Word(heard.text, heard.start, heard.end))
                }
            }
        }
        return words
    }

    private struct Heard: Decodable {
        let text: String
        let start, end: TimeInterval
        /// Written without a space before it.
        let join: Bool?
    }

    // MARK: Language

    /// How much the speech sounds like each language; empty without speech.
    private func likelihoods(_ samples: [Float]) -> [String: Float] {
        var speech = [Float](repeating: 0, count: samples.count)
        let count = Int(tinylid_speech(listener, samples, samples.count, &speech))
        var all = [Float](repeating: 0, count: Int(tinylid_num_languages(listener)))
        guard count > 0, tinylid_predict_parallel(listener, speech, count, UInt32(SpeechEngine.sampleRate), 0, &all) == 0 else { return [:] }
        return places.filter { place in Self.packs.contains { $0.0 == place.key } }.mapValues { all[$0] }
    }

    /// Stays with the language until another one is clear. In 432 clips of real speech the listener was wrong 19 times,
    /// but never with nine tenths of the likelihood.
    static func language(after current: String, heard: [String: Float]) -> String {
        guard let best = heard.max(by: { $0.value < $1.value }), best.value >= 0.9 * heard.values.reduce(0, +), best.value > 0 else { return current }
        return best.key
    }

    /// Cuts at pauses into pieces of at least two seconds, so that each has enough speech to hear its language.
    static func pieces(_ samples: [Float]) -> [Range<Int>] {
        let window = SpeechEngine.sampleRate / 10, shortest = 2 * SpeechEngine.sampleRate
        let levels = stride(from: 0, to: samples.count - window + 1, by: window).map { vDSP.rootMeanSquare(samples[$0..<$0 + window]) }
        // A tenth of the voice, because no room is silent.
        let quiet = max(0.003, (levels.sorted().dropLast(levels.count / 10).last ?? 0) / 10)
        var pieces: [Range<Int>] = [], start = 0, pause = 0
        for (index, level) in (levels + [1]).enumerated() {
            if level < quiet {
                pause += 1
                continue
            }
            // Three tenths of a second are longer than the gap before a "t" or "k".
            let cut = (index - pause / 2) * window
            if pause >= 3, index < levels.count, cut - start >= shortest, samples.count - cut >= shortest {
                pieces.append(start..<cut)
                start = cut
            }
            pause = 0
        }
        return pieces + [start..<samples.count]
    }

    /// The fast cores of one cluster, as the library advises: every step waits for its slowest core.
    private static let threads: UInt32 = {
        var count: Int32 = 0, size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.perflevel0.cpusperl2", &count, &size, nil, 0) == 0 && count > 0 ? UInt32(count) : 4
    }()

    private static func text(_ characters: [CChar]) -> String {
        String(decoding: characters.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }

    private static func with<Result>(_ data: Data, _ work: (UnsafePointer<UInt8>?, Int) -> Result) -> Result {
        data.withUnsafeBytes { work($0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
    }
}
