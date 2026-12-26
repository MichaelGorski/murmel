import Foundation
import NaturalLanguage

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
        "beim", "letzte", "letzten", "nächsten", "ersten", "zweiten", "dritten", "unser", "unsere", "unseren", "unserem", "unserer", "euer", "eure", "euren",
        "the", "a", "an", "this", "that", "another", "each", "every", "one", "no", "my", "your", "first", "last", "second", "trial", "our", "their", "its",
    ]
    /// These belong to a noun of another gender, so they stand for something themselves: "So machen wir das Punkt."
    private enum Gender {
        case masculine, feminine, neuter
        /// "Fragezeichen" can also be several.
        case neuterOrMany

        var foreign: Set<String> {
            switch self {
            case .masculine: ["das", "die", "diese", "dieses", "eine", "keine", "jede", "jedes", "meine", "deine", "unsere", "eure"]
            case .feminine: ["das", "der", "den", "dem", "dieser", "dieses", "diesen", "diesem", "ein", "einen", "einem", "kein", "keinen", "mein", "meinen", "dein", "deinen"]
            case .neuter: ["der", "den", "die", "diese", "dieser", "diesen", "eine", "einen", "keine", "keinen", "jede", "jeder", "jeden", "meine", "meinen", "deine", "deinen"]
            case .neuterOrMany: ["der", "den", "eine", "einen", "einer", "jede", "jeder", "jeden"]
            }
        }

        /// How an adjective ends between this article and the noun: "ein guter", "der gute", "den guten". "Schneller" and
        /// "teuer" after "das" are none.
        func ending(after article: String?) -> String {
            let isOpen = article == nil || ["ein", "kein", "mein", "dein", "sein", "unser", "euer"].contains(article)
            return switch self {
            case .feminine: "e"
            case .masculine: isOpen ? "er" : ["der", "dieser", "jeder"].contains(article) ? "e" : "en"
            case .neuter, .neuterOrMany: isOpen ? "es" : ["das", "dieses", "jedes"].contains(article) ? "e" : "en"
            }
        }
    }
    private static let genders: [String: Gender] = [
        "punkt": .masculine, "doppelpunkt": .masculine, "strichpunkt": .masculine, "gedankenstrich": .masculine, "bindestrich": .masculine,
        "neuer absatz": .masculine, "neuen absatz": .masculine, "zeilenumbruch": .masculine, "stichpunkt": .masculine, "aufzählungspunkt": .masculine,
        "spiegelstrich": .masculine, "neue zeile": .feminine, "nächste zeile": .feminine, "komma": .neuter, "semikolon": .neuter,
        "klammer auf": .feminine, "klammer zu": .feminine, "fragezeichen": .neuterOrMany, "ausrufezeichen": .neuterOrMany,
    ]
    private static let digits: Set = [
        "null", "eins", "ein", "zwei", "drei", "vier", "fünf", "sechs", "sieben", "acht", "neun", "zehn", "elf", "zwölf", "nummer",
        "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "number",
    ]
    /// "Um zu speichern, drück Enter."
    private static let conditions: Set = [
        "wenn", "sobald", "falls", "nachdem", "bevor", "um", "zum", "dann", "danach", "if", "when", "once", "after", "before", "to", "then", "as", "next",
    ]
    /// "Du musst nur noch speichern, Enter drücken."
    private static let duties: Set = ["muss", "musst", "müsst", "müssen", "sollst", "sollt", "solltest", "kannst", "könnt", "man", "must", "should", "need", "have", "just"]
    private static func isNumber(_ word: String) -> Bool { digits.contains(word.lowercased()) || word.contains(where: \.isNumber) }

    public init(_ raw: String) {
        var rest = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let match = rest.firstMatch(of: /(?i)^(.*\S)\s+(?:press enter|hit enter|enter drücken|drücke? enter)[.!]?$/) {
            // A message that was sent cannot be taken back, two words too many can. So the command has to stand apart, and
            // "Wenn du fertig bist, drück Enter" is about the key.
            let before = String(match.1), sentence = WordErrors.words(before.dropLast().split(whereSeparator: { ".!?…".contains($0) }).last.map(String.init) ?? "")
            let isApart = before.last.map { ".!?…".contains($0) } == true
                || (before.last.map { ",;:".contains($0) } == true && !Self.conditions.contains(sentence.first ?? "")
                    && !sentence.contains { ["wenn", "sobald", "when", "once"].contains($0) || Self.duties.contains($0) })
            if isApart {
                pressesReturn = true
                rest = before.last.map { ",;:".contains($0) } == true ? String(before.dropLast()) : before
            }
        }
        var part = ""
        while let match = rest.firstMatch(of: /(?i)(?:^|\s+)(neuer absatz|neuen absatz|new paragraph|neue zeile|nächste zeile|zeilenumbruch|new line|next line|line break)(?=[\s,.;:!?]|$)[,.;:]?\s*/) {
            let before = String(rest[..<match.range.lowerBound]), after = String(rest[match.range.upperBound...])
            // "our new line of products" is about a line even without a comma.
            let isThing = Self.isThing(match.1.lowercased(), after: part + before) || after.hasPrefix("of ")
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

    /// "the comma", "ein sehr guter Punkt", "our brand new line": the words in front say that the next one is a thing and
    /// not a command.
    private static func isThing(_ name: String, after before: String, isAlsoAWord: Bool = false) -> Bool {
        let isGerman = !englishSigns.contains(name), foreign = genders[name]?.foreign ?? []
        func isArticle(_ word: String) -> Bool { articles.contains(word.lowercased()) && !foreign.contains(word.lowercased()) }
        // Only the words of the same clause.
        let clause = before.split(omittingEmptySubsequences: false, whereSeparator: { ".,;:!?".contains($0) }).last.map(String.init) ?? ""
        let words = clause.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let last = words.last else { return false }
        if isArticle(last) { return true }
        // "Is that right question mark": further away, "that" is no article.
        let place = words.lastIndex { isArticle($0) && !["that", "this"].contains($0.lowercased()) }.flatMap { words.count - $0 <= 3 ? $0 : nil }
        // "Guter Punkt." has no article.
        guard place != nil || (isGerman && isAlsoAWord && words.count <= 2 && last.hasSuffix("er")) else { return false }
        let between = place.map { words[($0 + 1)...] } ?? words[...]
        guard place == nil || between.allSatisfy({ $0.first?.isLowercase == true }) else { return false }
        // "Eine ganz neue Zeile", "a brand new line". "Die Liste ist komplett" has a verb in between.
        if place != nil, between.count == 1, ["brand", "ganz", "völlig", "komplett", "whole"].contains(last) { return true }
        if isGerman {
            // "Die drei Fragezeichen", but "Kommst du um drei Fragezeichen".
            if place != nil, between.count == 1, isNumber(last), genders[name] == .neuterOrMany { return true }
            // Only a form such as "guter" describes the next word; "gut" and "gekauft" do not.
            let ending = (genders[name] ?? .masculine).ending(after: place.map { words[$0].lowercased() })
            guard last.hasSuffix(ending), !adverbs.contains(last.lowercased()) else { return false }
            // "Ich will den sehen Punkt": after "will", the word at the end is a verb.
            if ending == "en", between.count > 1 || words.contains(where: { modals.contains($0.lowercased()) }) { return false }
        } else if isAlsoAWord, between.count == 1 {
            return true  // "our notice period"
        }
        return areDescriptions(between.count, atTheEndOf: words, isGerman: isGerman)
    }

    private static let modals: Set = [
        "will", "willst", "wollen", "wollt", "kann", "kannst", "können", "könnt", "könnte", "könnten", "muss", "musst", "müssen", "müsst", "soll", "sollst", "sollen",
        "sollte", "sollten", "darf", "darfst", "dürfen", "möchte", "möchten", "lass", "lasst", "würde", "würden", "werde", "wird", "werden",
    ]
    /// These only look like "guter".
    private static let adverbs: Set = [
        "heute", "immer", "wieder", "leider", "später", "weiter", "alles", "selber", "besser", "gerne", "lange", "bitte", "danke", "vorher", "nachher", "hinterher",
        "bisher", "daher", "hier", "über", "unter", "aber", "oder", "eher", "früher", "näher", "sicher", "super", "lieber", "heiter", "mehrere", "viele", "alle",
    ]

    private static func areDescriptions(_ count: Int, atTheEndOf words: [String], isGerman: Bool) -> Bool {
        let text = words.suffix(8).joined(separator: " ") + (isGerman ? " Punkt" : " sign"), tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = text
        tagger.setLanguage(isGerman ? .german : .english, range: text.startIndex..<text.endIndex)
        let tags = tagger.tags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass, options: [.omitWhitespace, .omitPunctuation]).map(\.0)
        let described = tags.dropLast().suffix(count)
        return described.count == count && described.last == .adjective && described.allSatisfy { $0 == .adjective || $0 == .adverb }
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

    private static let englishSigns: Set = [
        "question mark", "exclamation mark", "exclamation point", "semicolon", "colon", "comma", "full stop", "period", "open parenthesis", "close parenthesis", "hyphen",
        "new paragraph", "new line", "next line", "line break", "bullet point",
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
            let next = after.split(whereSeparator: \.isWhitespace).first.map(String.init)
            guard let last = before.split(whereSeparator: \.isWhitespace).last.map(String.init) else { continue }
            // "Passt das Fragezeichen?": the recogniser heard a question, so the sign was meant.
            let isQuestion = text.substring(with: match.range(at: 2)).contains("?") && ["fragezeichen", "question mark"].contains(name)
                && ["das", "die", "that", "this"].contains(last.lowercased())
            guard isQuestion || !isThing(name, after: before, isAlsoAWord: isAlsoAWord) else { continue }
            if name == "colon", next?.lowercased().hasPrefix("cancer") == true { continue }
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
        for match in text.matches(of: /(?i)\b(stichpunkt|aufzählungspunkt|spiegelstrich|bullet point)\b[,:]?\s+/) {
            let before = String(text[..<match.range.lowerBound]), last = WordErrors.words(before).last ?? ""
            // "Bullet point by bullet point" and "the second bullet point" are no list.
            let isApart = before.isEmpty || before.contains(/[.,;:!?]\s*$/)
            if isApart || !(between.contains(last) || isThing(match.1.lowercased(), after: before)) { bullets.append(match.range) }
        }
        return bullets.count > 1 ? list(text, bullets) { _ in "- " } : text
    }

    private static let between: Set = ["für", "um", "nach", "zu", "von", "pro", "per", "als", "mit", "by", "after", "from", "to", "as", "with", "for"]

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
