import Foundation

/// Text on its way into another app: always plain, and formatted when something in it is.
public struct Passage: Sendable, Equatable {
    public var plain: String
    public var html: String?

    public init(_ plain: String, html: String? = nil) {
        self.plain = plain
        self.html = html
    }

    /// Reads `**bold**`, `*italic*` and `[text](address)`. Everything else stays as it is.
    public init(markup: String) {
        var plain = "", html = "", isFormatted = false, rest = markup[...]
        let pattern = /\*\*(?<bold>[^*\s](?:[^*]*[^*\s])?)\*\*|\*(?<italic>[^*\s](?:[^*]*[^*\s])?)\*|\[(?<text>[^\]\n]+)\]\((?<address>[^()\s]+)\)/
        while let match = rest.firstMatch(of: pattern) {
            // "5*3*2" is a calculation.
            func isPartOfAWord(_ index: String.Index?) -> Bool { index.map { markup[$0].isLetter || markup[$0].isNumber } ?? false }
            let start = match.range.lowerBound, end = match.range.upperBound
            if match.text == nil, isPartOfAWord(start > markup.startIndex ? markup.index(before: start) : nil) || isPartOfAWord(end < markup.endIndex ? end : nil) {
                // The whole sign: the second star of "**" does not start anything new.
                let sign = rest[..<(rest[start...].firstIndex { $0 != "*" } ?? end)]
                plain += sign
                html += Self.escaped(String(sign))
                rest = rest[sign.endIndex...]
                continue
            }
            let before = String(rest[..<start])
            plain += before
            html += Self.escaped(before)
            if let bold = match.bold {
                plain += bold
                html += "<b>\(Self.escaped(String(bold)))</b>"
            } else if let italic = match.italic {
                plain += italic
                html += "<i>\(Self.escaped(String(italic)))</i>"
            } else if let text = match.text, let address = match.address {
                plain += "\(text) (\(address))"
                html += "<a href=\"\(Self.escaped(String(address)))\">\(Self.escaped(String(text)))</a>"
            }
            isFormatted = true
            rest = rest[match.range.upperBound...]
        }
        self.plain = plain + rest
        self.html = isFormatted ? html + Self.escaped(String(rest)) : nil
    }

    static func escaped(_ text: String) -> String {
        text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;").replacing("\"", with: "&quot;")
            .replacing("\n", with: "<br>")
    }
}

/// A few spoken words that stand for a longer text.
public struct Snippet: Codable, Sendable, Identifiable, Hashable {
    public let id: UUID
    public var trigger: String
    /// May contain the formatting that `Passage(markup:)` reads.
    public var text: String

    public init(id: UUID = UUID(), trigger: String, text: String) {
        self.id = id
        self.trigger = trigger
        self.text = text
    }

    /// Puts in the texts of all snippets that are spoken as whole words. The longest one wins.
    public static func expand(_ text: String, with snippets: [Snippet]) -> Passage {
        let snippets = snippets.filter { !WordErrors.words($0.trigger).isEmpty }
        // Said alone, the signs around it do not count.
        let words = WordErrors.words(text)
        if let alone = snippets.first(where: { WordErrors.words($0.trigger) == words }) { return whole([Passage(markup: alone.text)]) }

        func key(_ text: String) -> String { text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        let known = Dictionary(snippets.map { (key($0.trigger), $0) }, uniquingKeysWith: { first, _ in first })
        guard !known.isEmpty else { return Passage(text) }
        let patterns = known.keys.sorted { $0.count > $1.count }.map {
            $0.split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "\\s+")
        }
        // Marks every place with a sign no text contains, so that a snippet cannot trigger another one.
        var used: [Passage] = []
        let marked = text.replacingWords(matching: patterns) { match, _ in
            guard let snippet = known[key(match)] else { return nil }
            used.append(Passage(markup: snippet.text))
            return "\u{FFFC}"
        }
        guard !used.isEmpty else { return Passage(text) }
        var parts: [Passage] = []
        for (index, piece) in marked.split(separator: "\u{FFFC}", omittingEmptySubsequences: false).enumerated() {
            if index > 0, index <= used.count { parts.append(used[index - 1]) }
            parts.append(Passage(String(piece)))
        }
        return whole(parts)
    }

    private static func whole(_ parts: [Passage]) -> Passage {
        let html = parts.contains { $0.html != nil } ? "<meta charset=\"utf-8\">" + parts.map { $0.html ?? Passage.escaped($0.plain) }.joined() : nil
        return Passage(parts.map(\.plain).joined(), html: html)
    }

    /// Reads a table with two columns: trigger and text.
    public static func parse(table: String) -> [Snippet] {
        Table.rows(table).compactMap { row in
            guard row.count > 1, !WordErrors.words(row[0]).isEmpty, !row[1].isEmpty else { return nil }
            return Snippet(trigger: row[0].trimmingCharacters(in: .whitespaces), text: row[1])
        }
    }
}

/// One list of things the user made, in one readable file. Throws when it cannot be read, so that nobody saves an empty
/// list over it.
public struct ListStore<Item: Codable & Sendable>: Sendable {
    public let file: URL

    public init(_ name: String, folder: URL = Folders.library) { file = folder.appending(path: name) }

    public func all() throws -> [Item] {
        try JSON.load([Item].self, from: file) ?? []
    }

    public func save(_ items: [Item]) throws { try JSON.save(items, over: [Item].self, to: file) }
}

public typealias SnippetStore = ListStore<Snippet>
extension ListStore where Item == Snippet {
    public init(folder: URL = Folders.library) { self.init("snippets.json", folder: folder) }
}
