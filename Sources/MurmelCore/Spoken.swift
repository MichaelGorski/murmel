import Foundation

/// Signs, lines and lists that somebody says instead of typing them. Works on the words alone, without a model, so the
/// same words always give the same result.
public struct Spoken: Sendable, Equatable {
    /// The texts between the breaks. There is always at least one.
    public private(set) var parts: [String] = []
    /// What stands between them: a new line or an empty one.
    public private(set) var breaks: [String] = []
    /// "Press enter" at the end sends the message.
    public private(set) var pressesReturn = false

    /// After these words, the next one is a thing and not a command: "the comma", "eine neue Zeile".
    private static let articles: Set = [
        "der", "die", "das", "dem", "den", "des", "ein", "eine", "einen", "einem", "einer", "eines", "kein", "keine", "keinen", "dieser", "diese",
        "dieses", "diesen", "diesem", "jeder", "jede", "jedes", "jeden", "mein", "meine", "meinen", "dein", "deine", "deinen", "sein", "seinen", "am", "im", "zum", "vom",
        "beim", "letzte", "letzten", "nächsten", "ersten", "zweiten", "dritten",
        "the", "a", "an", "this", "that", "another", "each", "every", "one", "no", "my", "your", "first", "last", "second", "trial",
    ]
    private static let digits: Set = [
        "null", "eins", "ein", "zwei", "drei", "vier", "fünf", "sechs", "sieben", "acht", "neun", "zehn", "elf", "zwölf", "nummer",
        "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "number",
    ]
    private static func isNumber(_ word: String) -> Bool { digits.contains(word.lowercased()) || word.contains(where: \.isNumber) }

    public init(_ raw: String) {
        var rest = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let match = rest.firstMatch(of: /(?i)^(.*\S)\s+(?:press enter|hit enter|enter drücken|drücke? enter)[.!]?$/) {
            let before = String(match.1), last = WordErrors.words(before).last ?? ""
            let needsIt: Set = ["musst", "muss", "müssen", "sollst", "soll", "kannst", "kann", "to", "must", "should", "you", "and", "und", "then", "dann", "or", "oder", "bitte"]
            if before.last.map({ ".!?,;".contains($0) }) == true || !needsIt.contains(last) {
                pressesReturn = true
                rest = before.last.map { ",;".contains($0) } == true ? String(before.dropLast()) : before
            }
        }
        var part = ""
        while let match = rest.firstMatch(of: /(?i)(?:^|\s+)(neuer absatz|neuen absatz|new paragraph|neue zeile|nächste zeile|zeilenumbruch|new line|next line|line break)(?=[\s,.;:!?]|$)[,.;:]?\s*/) {
            let before = String(rest[..<match.range.lowerBound]), after = String(rest[match.range.upperBound...])
            let isThing = Self.articles.contains(WordErrors.words(part + before).last ?? "") && !(before.last.map { ".,;:!?".contains($0) } ?? false)
            if isThing || (part + before).trimmingCharacters(in: .whitespaces).isEmpty || after.isEmpty {
                part += String(rest[..<match.range.upperBound])
            } else {
                parts.append(Self.trimmed(part + before))
                part = ""
                breaks.append(match.1.lowercased().contains(/absatz|paragraph/) ? "\n\n" : "\n")
            }
            rest = after
        }
        parts.append(Self.trimmed(part + rest))
    }

    /// Without a comma at the end, which belonged to the command.
    private static func trimmed(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.last.map { ",;".contains($0) } == true ? String(text.dropLast()) : text
    }

    // MARK: Signs

    private enum Sign {
        case after(String), open(String), joining(String)
    }
    private static let signs: [(name: String, sign: Sign, isAlsoAWord: Bool)] = [
        ("fragezeichen", .after("?"), false), ("question mark", .after("?"), false),
        ("ausrufezeichen", .after("!"), false), ("exclamation mark", .after("!"), false), ("exclamation point", .after("!"), false),
        ("semikolon", .after(";"), false), ("strichpunkt", .after(";"), false), ("semicolon", .after(";"), false),
        ("doppelpunkt", .after(":"), false), ("colon", .after(":"), false),
        ("komma", .after(","), false), ("comma", .after(","), false),
        ("full stop", .after("."), false), ("punkt", .after("."), true), ("period", .after("."), true),
        ("gedankenstrich", .after(" –"), false),
        ("klammer auf", .open("("), false), ("open parenthesis", .open("("), false),
        ("klammer zu", .after(")"), false), ("close parenthesis", .after(")"), false),
        ("bindestrich", .joining("-"), false), ("hyphen", .joining("-"), false),
    ]

    /// Writes "Hallo Komma Anna" as "Hallo, Anna".
    public static func signs(in raw: String) -> String {
        let names = signs.map(\.name).joined(separator: "|")
        guard let expression = try? NSRegularExpression(pattern: "(?<=\\s)(\(names))([,.;:!?]*)(?=\\s|$)", options: .caseInsensitive) else { return raw }
        let text = raw as NSString
        var result = "", end = 0
        for match in expression.matches(in: raw, range: NSRange(location: 0, length: text.length)) {
            let name = text.substring(with: match.range(at: 1)).lowercased()
            guard let (_, sign, isAlsoAWord) = signs.first(where: { $0.name == name }) else { continue }
            let before = result + text.substring(with: NSRange(location: end, length: match.range.location - end))
            let after = text.substring(from: match.range.location + match.range.length)
            let words = before.split(whereSeparator: \.isWhitespace).suffix(2).map(String.init), next = after.split(whereSeparator: \.isWhitespace).first.map(String.init)
            guard let last = words.last, !articles.contains(last.lowercased()) else { continue }
            // "ein wichtiger Punkt": the article stands before the adjective.
            if words.count == 2, articles.contains(words[0].lowercased()), last.first?.isLowercase == true, isAlsoAWord { continue }
            if isNumber(last), next.map(isNumber) == true { continue }  // "drei Komma fünf"
            if isAlsoAWord, let next, next.first?.isUppercase != true || isNumber(next) { continue }

            var kept = before.trimmingCharacters(in: .whitespaces)
            switch sign {
            case .after(let sign):
                while let last = kept.last, ",;:.".contains(last) { kept.removeLast() }
                result = kept + sign
                end = match.range.location + match.range.length
            case .open(let sign):
                result = kept + " " + sign
                end = match.range.location + match.range.length + after.prefix { $0.isWhitespace }.utf16.count
            case .joining(let sign):
                result = kept + sign
                end = match.range.location + match.range.length + after.prefix { $0.isWhitespace }.utf16.count
            }
        }
        return result + text.substring(from: end)
    }

    // MARK: Lists

    private static let counts: [(names: [String], least: Int)] = [
        (["erstens", "zweitens", "drittens", "viertens", "fünftens", "sechstens", "siebtens", "achtens", "neuntens", "zehntens"], 2),
        (["firstly", "secondly", "thirdly", "fourthly", "fifthly", "sixthly"], 2),
        (["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth"], 3),
        (["punkt eins", "punkt zwei", "punkt drei", "punkt vier", "punkt fünf", "punkt sechs"], 2),
        (["number one", "number two", "number three", "number four", "number five", "number six"], 2),
    ]

    /// Writes "erstens …, zweitens …" and "Stichpunkt …, Stichpunkt …" as a list.
    public static func lists(in text: String) -> String {
        for count in counts {
            var places: [Range<String.Index>] = []
            for name in count.names {
                guard let place = marker(name, in: text, from: places.last?.upperBound ?? text.startIndex) else { break }
                places.append(place)
            }
            if places.count >= count.least { return list(text, places) { "\($0 + 1). " } }
        }
        var bullets: [Range<String.Index>] = []
        while let place = marker("stichpunkt|aufzählungspunkt|spiegelstrich|bullet point", in: text, from: bullets.last?.upperBound ?? text.startIndex) { bullets.append(place) }
        return bullets.count > 1 ? list(text, bullets) { _ in "- " } : text
    }

    /// Only at the start of a clause: "the second time" does not count.
    private static func marker(_ name: String, in text: String, from start: String.Index) -> Range<String.Index>? {
        let pattern = "(?<=^|[.,;:!?]\\s|\\n|\\bund\\s|\\band\\s|\\bsowie\\s)(?:\(name))(?![\\p{L}\\p{N}])[,:]?\\s+"
        return text.range(of: pattern, options: [.regularExpression, .caseInsensitive], range: start..<text.endIndex)
    }

    private static func list(_ text: String, _ places: [Range<String.Index>], sign: (Int) -> String) -> String {
        var items = places.indices.map { index in
            text[places[index].upperBound..<(index + 1 < places.count ? places[index + 1].lowerBound : text.endIndex)]
                .replacing(/[\s,;]*(?:\b(?:und|and|sowie)\s*)?$/, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // What comes after the last point is not part of it, unless the points have several sentences.
        var rest = ""
        let isShort = !items.dropLast().contains { $0.contains(/[.!?]\s/) }
        if isShort, let end = items[items.count - 1].firstRange(of: /[.!?]\s+/) {
            rest = "\n" + items[items.count - 1][end.upperBound...]
            items[items.count - 1] = String(items[items.count - 1][..<end.upperBound]).trimmingCharacters(in: .whitespaces)
        }
        guard !items.contains("") else { return text }
        var intro = text[..<places[0].lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        if intro.last == "," { intro.removeLast() }
        if let last = intro.last, last.isLetter || last.isNumber { intro += ":" }
        let lines = items.enumerated().map { index, item in
            let item = item.hasSuffix(".") && isShort ? String(item.dropLast()) : item
            return sign(index) + item.prefix(1).uppercased() + item.dropFirst()
        }
        return ((intro.isEmpty ? [] : [intro]) + lines).joined(separator: "\n") + rest
    }
}
