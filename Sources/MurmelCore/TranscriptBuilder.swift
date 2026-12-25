import Foundation

public struct Word: Sendable, Equatable {
    public var text: String
    public var start: TimeInterval
    public var end: TimeInterval

    public init(_ text: String, _ start: TimeInterval, _ end: TimeInterval) {
        self.text = text
        self.start = start
        self.end = end
    }

    var plain: String { WordErrors.words(text).joined() }
}

/// A stretch of speech by one of the others.
public struct SpeakerSpan: Sendable, Equatable {
    public let speaker: Int
    public let start: TimeInterval
    public let end: TimeInterval

    public init(speaker: Int, start: TimeInterval, end: TimeInterval) {
        self.speaker = speaker
        self.start = start
        self.end = end
    }

    public var range: ClosedRange<TimeInterval> { start...max(start, end) }
}

/// Puts the words of both tracks and the speaker changes together to one conversation.
public enum TranscriptBuilder {
    /// A longer pause starts a new turn.
    static let pause: TimeInterval = 1.5
    /// So long may a pause in the middle of a sentence be.
    static let thinking: TimeInterval = 10
    /// A long monologue is cut at sentence ends, so that a summary can point to a place in it.
    static let longTurn: TimeInterval = 40

    /// `spans` says who speaks among the others. `room` says the same for the microphone when several people sit at it;
    /// otherwise its words belong to the user, who is speaker 0. The rest is numbered in the order of the first words.
    /// Also returns which speakers sit at the microphone.
    static func build(
        me: [Word], others: [Word], spans: [SpeakerSpan], room: [SpeakerSpan] = []
    ) -> (transcript: Transcript, atMicrophone: Set<Int>) {
        let user = -1, roomOffset = 1_000
        let own = withoutEcho(me, of: others)
        let ownSpeakers = room.isEmpty ? own.map { _ in user } : speakers(of: own, spans: room).map { roomOffset + ($0 ?? 0) }
        let pieces = turns(zip(ownSpeakers, own)) + turns(zip(speakers(of: others, spans: spans).map { $0 ?? 0 }, others))

        var numbers = [user: 0]
        let turns = joined(pieces.sorted { $0.start < $1.start }).enumerated().map { index, turn in
            let number = numbers[turn.speaker] ?? numbers.count
            numbers[turn.speaker] = number
            return Turn(id: index + 1, speaker: number, start: turn.start, end: turn.end, text: turn.text)
        }
        let transcript = Transcript(speakers: Set(turns.map(\.speaker)).sorted().map { Speaker(id: $0) }, turns: turns)
        return (transcript, Set(numbers.filter { $0.key == user || $0.key >= roomOffset }.values))
    }

    /// Somebody who thinks in the middle of a sentence has not finished it, unless another one speaks in the meantime.
    private static func joined(_ turns: [Turn]) -> [Turn] {
        turns.reduce(into: []) { result, turn in
            guard let last = result.last, last.speaker == turn.speaker, turn.start - last.end < thinking, !endsSentence(last.text)
            else { return result.append(turn) }
            result[result.count - 1] = Turn(id: 0, speaker: last.speaker, start: last.start, end: turn.end, text: "\(last.text) \(turn.text)")
        }
    }

    private static func endsSentence(_ text: String) -> Bool { text.last.map { ".!?…".contains($0) } ?? false }

    private static func turns(_ words: some Sequence<(Int, Word)>) -> [Turn] {
        var result: [Turn] = []
        var open: [Word] = []
        var speaker = 0
        func close() {
            guard let first = open.first, let last = open.last else { return }
            result.append(
                Turn(id: 0, speaker: speaker, start: first.start, end: last.end, text: open.map(\.text).joined(separator: " ")))
            open = []
        }
        for (who, word) in words {
            if let last = open.last {
                let isLong = endsSentence(last.text) && last.end - open[0].start > longTurn
                if who != speaker || word.start - last.end > pause || isLong { close() }
            }
            speaker = who
            open.append(word)
        }
        close()
        return result
    }

    /// The speaker of every word: the one who speaks in its middle, otherwise the nearest one.
    static func speakers(of words: [Word], spans: [SpeakerSpan]) -> [Int?] {
        guard !spans.isEmpty else { return words.map { _ in nil } }
        var found = words.map { word -> Int? in
            let middle = (word.start + word.end) / 2
            // Of two people talking at once, the shorter span is the interjection.
            let covering = spans.filter { $0.start <= middle && middle <= $0.end }.min { $0.end - $0.start < $1.end - $1.start }
            return (covering ?? spans.min { distance($0, middle) < distance($1, middle) })?.speaker
        }
        // A single word that seems to come from someone else in the middle of a sentence is an error at the edge.
        for index in found.indices.dropFirst().dropLast()
        where found[index - 1] == found[index + 1] && found[index] != found[index - 1]
            && words[index].start - words[index - 1].end < 0.3 && words[index + 1].start - words[index].end < 0.3 {
            found[index] = found[index - 1]
        }
        return found
    }

    private static func distance(_ span: SpeakerSpan, _ time: TimeInterval) -> TimeInterval {
        time < span.start ? span.start - time : max(0, time - span.end)
    }

    /// Without headphones the microphone also hears the others. Drops runs of words that they said at the same moment.
    static func withoutEcho(_ me: [Word], of others: [Word]) -> [Word] {
        var from = 0
        let echoed = me.map { word -> Bool in
            while from < others.count, others[from].start < word.start - 1 { from += 1 }
            return others[from...].prefix { $0.start < word.start + 1 }.contains { $0.plain == word.plain }
        }
        var isEcho = [Bool](repeating: false, count: me.count)
        var index = 0
        while index < me.count {
            guard echoed[index] else { index += 1; continue }
            // A misheard word or two inside an echo belong to it.
            var last = index, matches = 1, next = index + 1
            while next < me.count, next - last <= 2, me[next].start - me[last].end < pause {
                if echoed[next] { last = next; matches += 1 }
                next += 1
            }
            if matches >= 3 { for position in index...last { isEcho[position] = true } }
            index = last + 1
        }
        return zip(me, isEcho).filter { !$1 }.map(\.0)
    }
}
