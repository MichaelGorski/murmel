import Foundation

/// Makes the text to insert from what was heard. The models come in from outside, so every step can be tested.
public struct Composer: Sendable {
    public struct Result: Sendable, Equatable {
        public var passage: Passage
        public var pressesReturn = false
        /// How many words are different from what was heard.
        public var edits = 0

        public init(passage: Passage, pressesReturn: Bool = false, edits: Int = 0) {
            self.passage = passage
            self.pressesReturn = pressesReturn
            self.edits = edits
        }
    }

    public var words: [WordEntry]
    public var snippets: [Snippet]
    public var style: StyleSettings
    /// The request of a transform that runs on everything.
    public var always: String?

    public init(words: [WordEntry], snippets: [Snippet], style: StyleSettings) {
        self.words = words
        self.snippets = snippets
        self.style = style
    }

    /// Everything the user set up, as it is in the files now.
    public init(folder: URL = Folders.library) {
        self.init(
            words: (try? WordList(folder: folder).entries()) ?? [], snippets: (try? SnippetStore(folder: folder).all()) ?? [],
            style: (try? .load(from: folder)) ?? StyleSettings())
    }

    /// True when the dictation also needs the large model.
    public func needsRewrite(app: String?) -> Bool { instructions(for: style.group(of: app)) != nil }

    /// `clean` removes fillers; it gets the spellings to use. `rewrite` changes the wording as its instructions say.
    public func compose(
        _ raw: String, app: String?, clean: @Sendable (String, [String]) async -> String,
        rewrite: @Sendable (String, String) async throws -> String
    ) async -> Result {
        let group = style.group(of: app)
        let spoken = style.formats ? Spoken(raw) : nil
        let isTerminal = AppGroup.isTerminal(app)
        let spellings = WordList.spellings(words)

        var parts: [String] = []
        for part in spoken?.parts ?? [raw] {
            let part = style.formats ? Spoken.signs(in: part) : part
            var text = style.cleanup == .none ? part : await clean(part, spellings)
            text = WordList.replace(in: text, with: words)
            if style.formats, group != .code { text = Spoken.lists(in: text) }
            parts.append(text)
        }
        var text = parts[0]
        for (index, separator) in (spoken?.breaks ?? []).enumerated() {
            var next = parts[index + 1]
            if style.cleanup != .none, !isTerminal, let greeting = Self.greeting(text) {
                text = greeting.text
                // German goes on in lower case after "Hallo Anna,".
                if greeting.isGerman, spoken?.parts[index + 1].first?.isLowercase == true { next = next.prefix(1).lowercased() + next.dropFirst() }
            }
            text += (isTerminal ? " " : separator) + next
        }

        if let instructions = instructions(for: group), let changed = try? await rewrite(text, instructions), !changed.isEmpty { text = changed }
        if group != .code { text = (style.tones[group] ?? .formal).apply(to: text) }
        let edits = WordErrors.count(reference: raw, heard: text)
        return Result(passage: Snippet.expand(text, with: snippets), pressesReturn: spoken?.pressesReturn ?? false, edits: edits)
    }

    private func instructions(for group: AppGroup) -> String? {
        if let always {
            let rules = group == .code ? "" : style.rules[group] ?? ""
            return rules.isEmpty ? always : "\(always)\nFollow these rules of the author:\n\(rules)"
        }
        guard group != .code else { return nil }
        let rules = style.rules[group]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let medium = "Make the text clearer and shorter where it rambles. Keep the meaning, every fact, the language, the tone and the form of address."
        if style.cleanup == .medium { return rules.isEmpty ? medium : "\(medium)\nFollow these rules of the author:\n\(rules)" }
        return rules.isEmpty ? nil : "Change only what these rules of the author ask for, and keep everything else word for word:\n\(rules)"
    }

    /// "Hallo Anna." alone in its line is a greeting and ends with a comma.
    private static func greeting(_ text: String) -> (text: String, isGerman: Bool)? {
        guard !text.contains("\n"), let match = text.wholeMatch(of: /(?i)((hallo|lieber?|guten|sehr|moin|servus|hi|hey|hello|dear|good)(?:\s+[\p{L}.\-]+){0,4}?)[.,]?/),
            !text.contains("?"), !text.contains("!") else { return nil }
        return (match.1.trimmingCharacters(in: .punctuationCharacters) + ",", ["hallo", "liebe", "lieber", "guten", "sehr", "moin", "servus"].contains(match.2.lowercased()))
    }
}
