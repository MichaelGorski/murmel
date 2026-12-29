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
    /// The last language of every source of sound. A lone "Ja" is too short to tell.
    private var last: [String: String] = [:]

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
    func words(_ samples: [Float], source: String) throws -> [Word] {
        let pieces = Self.pieces(samples)
        let languages = Self.languages(after: last[source] ?? Self.packs[0].0, heard: pieces.map { likelihoods(Array(samples[$0])) })
        last[source] = languages.last
        var runs: [(language: String, range: Range<Int>)] = []
        for (piece, language) in zip(pieces, languages) {
            if let last = runs.last, last.language == language {
                runs[runs.count - 1].range = last.range.lowerBound..<piece.upperBound
            } else {
                runs.append((language, piece))
            }
        }
        return try runs.flatMap { run in
            let start = Double(run.range.lowerBound) / Double(SpeechEngine.sampleRate)
            let sound = Array(samples[run.range])
            var words = try words(sound, in: run.language)
            // A short word of another language is nothing at all to a pack.
            for (other, _) in Self.packs where words.isEmpty && other != run.language { words = try self.words(sound, in: other) }
            return words.map { Word($0.text, $0.start + start, $0.end + start) }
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
        // The listener takes in half a minute of speech at most.
        let length = min(samples.count, 60 * SpeechEngine.sampleRate)
        var speech = [Float](repeating: 0, count: length)
        let count = Int(tinylid_speech(listener, samples, length, &speech))
        var all = [Float](repeating: 0, count: Int(tinylid_num_languages(listener)))
        guard count > 0, tinylid_predict_parallel(listener, speech, count, UInt32(SpeechEngine.sampleRate), 0, &all) == 0 else { return [:] }
        return places.filter { place in Self.packs.contains { $0.0 == place.key } }.mapValues { all[$0] }
    }

    /// The most likely language of every piece, when the language changes one time in six. So a piece that is hard to
    /// tell goes with its neighbours. Measured with real speech, see docs/benchmarks.md.
    static func languages(after current: String, heard: [[String: Float]]) -> [String] {
        let known = packs.map(\.0), change = log(Float(5))
        // The best way to end in each language, and what it costs.
        var ways = known.map { (path: [String](), cost: $0 == current ? 0 : change) }
        for piece in heard {
            ways = known.indices.map { index in
                let from = known.indices.min { ways[$0].cost + ($0 == index ? 0 : change) < ways[$1].cost + ($1 == index ? 0 : change) }!
                // The small addition keeps a sound that is no language at all from deciding anything.
                let cost = ways[from].cost + (from == index ? 0 : change) - log((piece[known[index]] ?? 0) + 0.002)
                return (ways[from].path + [known[index]], cost)
            }
        }
        let stay = known.firstIndex(of: current) ?? 0
        let best = known.indices.min { ways[$0].cost < ways[$1].cost }!
        return ways[best].cost < ways[stay].cost ? ways[best].path : ways[stay].path
    }

    /// Cuts at pauses into pieces of at least two seconds, so that each has enough speech to hear its language.
    static func pieces(_ samples: [Float]) -> [Range<Int>] {
        let window = SpeechEngine.sampleRate / 10
        let levels = stride(from: 0, to: samples.count - window + 1, by: window).map { vDSP.rootMeanSquare(samples[$0..<$0 + window]) }
        let sorted = levels.sorted()
        // No room is silent, and not every voice is loud: a little more than the noise, at most a tenth of the speech.
        let quiet = sorted.isEmpty ? 0 : max(0.003, min(sorted[sorted.count / 20] * 2.5, sorted[sorted.count * 9 / 10] / 10))

        // Three tenths of a second are longer than the gap before a "t" or "k".
        var cuts: [(place: Int, pause: Int)] = [], pause = 0
        for (index, level) in levels.enumerated() {
            if level < quiet { pause += 1; continue }
            if pause >= 3, index > pause { cuts.append(((index - pause / 2) * window, pause)) }
            pause = 0
        }
        // The shortest pauses go first until every piece is long enough: between two languages there is usually a longer one.
        func ends() -> [Int] { [0] + cuts.map(\.place) + [samples.count] }
        while let short = zip(ends(), ends().dropFirst()).map({ $1 - $0 }).firstIndex(where: { $0 < 2 * SpeechEngine.sampleRate }), !cuts.isEmpty {
            let beside = [short - 1, short].filter(cuts.indices.contains)
            cuts.remove(at: beside.min { cuts[$0].pause < cuts[$1].pause }!)
        }
        return zip(ends(), ends().dropFirst()).map { $0..<$1 }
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
