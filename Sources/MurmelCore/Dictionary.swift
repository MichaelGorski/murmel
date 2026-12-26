import Foundation

/// A spelling Murmel should know. With `wrong`, that text is always replaced.
public struct WordEntry: Sendable, Hashable, Identifiable {
    public var wrong: String?
    public var word: String
    public var id: Self { self }

    public init(wrong: String? = nil, word: String) {
        self.wrong = wrong
        self.word = word
    }

    /// The same without spaces around it; nil when there is nothing in it.
    public var cleaned: WordEntry? {
        func trimmed(_ text: String) -> String {
            text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        }
        let word = trimmed(word), wrong = wrong.map(trimmed)
        guard word.contains(where: { $0.isLetter || $0.isNumber || $0.isSymbol }) else { return nil }
        return WordEntry(wrong: wrong == "" || wrong == word ? nil : wrong, word: word)
    }

    var line: String { wrong.map { "\($0) -> \(word)" } ?? word }
}

/// The user's own spellings in a text file that any editor can open: `word` or `wrong -> right`, one per line.
public struct WordList: Sendable {
    public let file: URL

    public init(folder: URL = Folders.library) {
        file = folder.appending(path: "dictionary.txt")
    }

    public func entries() throws -> [WordEntry] { try lines().compactMap(Self.entry) }

    /// Leaves out what is already there.
    public func add(_ entries: [WordEntry]) throws {
        var known = Set(try self.entries())
        let new = entries.compactMap(\.cleaned).filter { known.insert($0).inserted }
        if !new.isEmpty { try write(try lines() + new.map(\.line)) }
    }

    public func remove(_ entries: [WordEntry]) throws {
        try write(lines().filter { line in Self.entry(line).map { !entries.contains($0) } ?? true })
    }

    public func replace(_ old: WordEntry, with new: WordEntry) throws {
        guard let new = new.cleaned else { return }
        try write(lines().map { Self.entry($0) == old ? new.line : $0 })
    }

    /// Throws when there is a file that cannot be read, so that nobody saves an empty list over it.
    private func lines() throws -> [String] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { throw UnreadableFile(file) }
        var lines = text.split(separator: /\r?\n/, omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" { lines.removeLast() }
        return lines
    }

    private func write(_ lines: [String]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let start = lines.isEmpty ? ["# Names and terms Murmel should spell like this, one per line, or: wrong -> right"] : lines
        try Data((start.joined(separator: "\n") + "\n").utf8).write(to: file, options: .atomic)
    }

    private static func entry(_ line: String) -> WordEntry? {
        guard !line.trimmingCharacters(in: .whitespaces).hasPrefix("#") else { return nil }
        let parts = line.split(separator: /\s*(?:->|→)\s*/, maxSplits: 1).map(String.init)
        return parts.count == 2 ? WordEntry(wrong: parts[0], word: parts[1]).cleaned : WordEntry(word: line).cleaned
    }

    // MARK: Use

    /// What the text model has to know: names and terms, also those behind a misheard one. The newest ones, because a long
    /// list makes the model worse.
    public static func spellings(_ entries: [WordEntry]) -> [String] {
        var seen: Set<String> = []
        return Array(entries.filter { entry in entry.wrong.map { Corrections.areAlike($0, entry.word) } ?? true }
            .map(\.word).filter { seen.insert($0).inserted }.suffix(100))
    }

    /// Whole words in any case; the longest one wins.
    public static func replace(in text: String, with entries: [WordEntry]) -> String {
        var right: [String: String] = [:]
        func key(_ text: String) -> String { text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        for entry in entries { if let wrong = entry.wrong { right[key(wrong)] = entry.word } }
        guard !right.isEmpty else { return text }
        let patterns = right.keys.sorted { $0.count > $1.count }.map {
            $0.split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "\\s+")
        }
        return text.replacingWords(matching: patterns) { match, isStart in
            guard let word = right[key(match)] else { return nil }
            // "iPhone" and "macOS" stay as they are.
            return isStart && match.first?.isUppercase == true && !word.contains(where: \.isUppercase) ? word.prefix(1).uppercased() + word.dropFirst() : word
        }
    }

    /// Reads a table with one column (word) or two (wrong, right), separated by commas, semicolons or tabs.
    public static func parse(table: String) -> [WordEntry] {
        var seen: Set<WordEntry> = []
        return Table.rows(table).compactMap { row in
            let cells = row.map { $0.trimmingCharacters(in: .whitespaces) }
            let entry = cells.count > 1 && !cells[1].isEmpty ? WordEntry(wrong: cells[0], word: cells[1]) : WordEntry(word: cells.first ?? "")
            return entry.cleaned.flatMap { seen.insert($0).inserted ? $0 : nil }
        }
    }
}

extension String {
    /// Replaces every match that stands alone as a word. `change` gets the match and whether a sentence starts with it.
    func replacingWords(matching patterns: [String], _ change: (String, Bool) -> String?) -> String {
        guard let expression = try? NSRegularExpression(
            pattern: "(?<![\\p{L}\\p{N}])(?:\(patterns.joined(separator: "|")))(?![\\p{L}\\p{N}])", options: .caseInsensitive)
        else { return self }
        let text = self as NSString
        var result = "", end = 0
        for match in expression.matches(in: self, range: NSRange(location: 0, length: text.length)) {
            let before = text.substring(to: match.range.location).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let new = change(text.substring(with: match.range), before.last.map { ".!?:".contains($0) } ?? true) else { continue }
            result += text.substring(with: NSRange(location: end, length: match.range.location - end)) + new
            end = match.range.location + match.range.length
        }
        return result + text.substring(from: end)
    }
}

/// Comma separated values as spreadsheets write them.
enum Table {
    static func rows(_ text: String) -> [[String]] {
        let separator = separator(of: text)
        var rows: [[String]] = [], row: [String] = [], cell = "", isQuoted = false
        var characters = Array(text.replacing("\u{FEFF}", with: "").replacing("\r\n", with: "\n"))[...]
        func close() {
            row.append(cell)
            cell = ""
        }
        while let character = characters.popFirst() {
            switch character {
            case "\"" where isQuoted && characters.first == "\"":
                characters.removeFirst()
                cell += "\""
            case "\"" where isQuoted || cell.isEmpty: isQuoted.toggle()
            case separator: if isQuoted { cell.append(character) } else { close() }
            case "\n" where !isQuoted:
                close()
                rows.append(row)
                row = []
            default: cell.append(character)
            }
        }
        close()
        return (rows + [row]).filter { $0.contains { !$0.isEmpty } }
    }

    /// A German Excel writes semicolons, because the comma belongs to the numbers. The sign of most lines wins, so that an
    /// address keeps its comma.
    private static func separator(of text: String) -> Character {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.replacing(/"[^"]*"/, with: "") }
        let counts = ["\t", ";", ","].map { sign in (sign: Character(sign), count: lines.count { $0.contains(sign) }) }
        return counts.reduce(counts[0]) { $1.count > $0.count ? $1 : $0 }.sign
    }
}

/// Learns names from what the user corrects in a dictation.
public enum Corrections {
    /// `isKnown` says whether a word is in the dictionary of the system. Only unknown ones are names or terms worth learning.
    public static func learn(from old: String, to new: String, isKnown: (String) -> Bool) -> [WordEntry] {
        let old = words(old), new = words(new)
        var entries: [WordEntry] = []
        for (removed, inserted) in gaps(old, new) where 1...3 ~= removed.count && 1...3 ~= inserted.count {
            let wrong = removed.joined(separator: " "), right = inserted.joined(separator: " ")
            guard right.count > 2, !right.contains(where: \.isNumber), areAlike(wrong, right), wrong.lowercased() != right.lowercased(),
                !inserted.allSatisfy(isKnown)
            else { continue }
            // Something that exists by itself may be meant the next time. Two words in place of one are a mistake.
            entries.append(removed.count == 1 && isKnown(wrong) ? WordEntry(word: right) : WordEntry(wrong: wrong, word: right))
        }
        return entries
    }

    /// True when one can be a misheard form of the other.
    static func areAlike(_ a: String, _ b: String) -> Bool {
        func letters(_ text: String) -> [Character] { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        let a = letters(a), b = letters(b)
        return !a.isEmpty && !b.isEmpty && 2 * distance(a, b) <= max(a.count, b.count)
    }

    private static func words(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: .punctuationCharacters) }.filter { !$0.isEmpty }
    }

    /// The places where both differ: what was there and what stands there now.
    private static func gaps(_ old: [String], _ new: [String]) -> [([String], [String])] {
        var removed: Set<Int> = [], inserted: Set<Int> = []
        for change in new.difference(from: old) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var gaps: [([String], [String])] = [], i = 0, j = 0
        while i < old.count || j < new.count {
            var gap: ([String], [String]) = ([], [])
            while removed.contains(i) { gap.0.append(old[i]); i += 1 }
            while inserted.contains(j) { gap.1.append(new[j]); j += 1 }
            if gap.0.isEmpty, gap.1.isEmpty { i += 1; j += 1 } else { gaps.append(gap) }
        }
        return gaps
    }

    private static func distance(_ a: [Character], _ b: [Character]) -> Int { WordErrors.distance(a, b) }
}
