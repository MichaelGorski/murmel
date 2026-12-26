import Foundation

/// The kind of app a text goes into.
public enum AppGroup: String, Codable, Sendable, CaseIterable, CodingKeyRepresentable {
    case personal, work, email, other
    /// Terminals, editors and AI chats: what was said goes in without any styling.
    case code

    private static let known: [AppGroup: [String]] = [
        .personal: [
            "com.apple.MobileSMS", "net.whatsapp.WhatsApp", "org.whispersystems.signal-desktop", "ru.keepcoder.Telegram", "org.telegram.desktop",
            "com.tdesktop.Telegram", "com.facebook.archon", "com.hnc.Discord", "jp.naver.line.mac", "ch.threema.threema-desktop",
        ],
        .work: [
            "com.tinyspeck.slackmacgap", "com.microsoft.teams2", "com.microsoft.teams", "Mattermost.Desktop", "im.riot.app", "us.zoom.xos",
            "com.cisco.webexmeetingsapp", "rocket.chat.desktop",
        ],
        .email: [
            "com.apple.mail", "com.microsoft.Outlook", "com.readdle.smartemail-Mac", "com.readdle.SparkDesktop", "com.superhuman.electron",
            "org.mozilla.thunderbird", "ch.protonmail.desktop", "com.mimestream.Mimestream", "it.bloop.airmail2", "io.canarymail.mac",
        ],
        .code: terminals + [
            "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "dev.zed.Zed", "com.apple.dt.Xcode", "com.anthropic.claudefordesktop",
            "com.openai.chat", "com.openai.codex", "ai.perplexity.mac",
        ],
    ]
    private static let terminals = [
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable", "net.kovidgoyal.kitty", "org.alacritty",
        "co.zeit.hyper", "com.github.wez.wezterm",
    ]

    public static func of(_ bundle: String?) -> AppGroup {
        guard let bundle else { return .other }
        return known.first { $0.value.contains(bundle) }?.key ?? .other
    }

    /// The apps Murmel sorts into this group by itself.
    public var apps: [String] { Self.known[self] ?? [] }

    /// A line break would run the command there.
    static func isTerminal(_ bundle: String?) -> Bool { bundle.map(terminals.contains) ?? false }
}

public enum Tone: String, Codable, Sendable, CaseIterable {
    case formal, casual, veryCasual, excited

    /// Changes only signs and capitals, never words. So it is instant and works in every language.
    public func apply(to text: String) -> String {
        switch self {
        case .formal: return text
        case .casual: return Self.withoutLastStop(text)
        case .veryCasual:
            // "PDF" and "GitHub" are names; only a capital at the front is a matter of style.
            return Self.withoutLastStop(text).replacing(/\S+/) { match in
                match.output.dropFirst().contains(where: \.isUppercase) ? String(match.output) : match.output.lowercased()
            }
        case .excited:
            var sentences: [String] = []
            text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { _, _, range, _ in sentences.append(String(text[range])) }
            for index in sentences.indices where index == sentences.count - 1 || Self.isShortSentence(sentences[index], before: sentences[index + 1]) {
                let sentence = sentences[index], end = sentence.lastIndex { !$0.isWhitespace }
                guard let end, sentence[end] == ".", !sentence[..<end].hasSuffix(".") else { continue }
                sentences[index].replaceSubrange(end...end, with: "!")
            }
            return sentences.joined()
        }
    }

    /// "Danke." and "Alles klar.", but not "Hallo Dr." or "3.", which macOS takes for sentences too.
    private static func isShortSentence(_ sentence: String, before next: String) -> Bool {
        let words = WordErrors.words(sentence)
        guard words.count <= 3, let last = words.last, next.first?.isUppercase == true, !last.contains(where: \.isNumber) else { return false }
        return last.count >= 4 || ["ja", "nein", "gut", "ok", "yes", "no", "hi", "hey", "yay", "top"].contains(last)
    }

    /// A message of up to ten sentences ends without a full stop.
    private static func withoutLastStop(_ text: String) -> String {
        guard text.hasSuffix("."), !text.hasSuffix("..") else { return text }
        var count = 0
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { _, _, _, _ in count += 1 }
        return count <= 10 ? String(text.dropLast()) : text
    }
}

/// What the user chose on the page "Style".
public struct StyleSettings: Codable, Sendable, Equatable {
    public enum Cleanup: String, Codable, Sendable, CaseIterable { case none, light, medium }

    public var tones: [AppGroup: Tone] = [:]
    /// Own rules in any language, for example "Always say du".
    public var rules: [AppGroup: String] = [:]
    /// Apps the user sorted by hand.
    public var apps: [String: AppGroup] = [:]
    public var cleanup = Cleanup.light
    /// Spoken signs and lines, lists, "press enter".
    public var formats = true

    public init() {}

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tones = (try? container.decode([AppGroup: Tone].self, forKey: .tones)) ?? [:]
        rules = (try? container.decode([AppGroup: String].self, forKey: .rules)) ?? [:]
        apps = (try? container.decode([String: AppGroup].self, forKey: .apps)) ?? [:]
        cleanup = (try? container.decode(Cleanup.self, forKey: .cleanup)) ?? .light
        formats = (try? container.decode(Bool.self, forKey: .formats)) ?? true
    }

    public func group(of bundle: String?) -> AppGroup { bundle.flatMap { apps[$0] } ?? AppGroup.of(bundle) }

    private static func file(_ folder: URL) -> URL { folder.appending(path: "styles.json") }

    public static func load(from folder: URL = Folders.library) throws -> StyleSettings {
        try JSON.load(StyleSettings.self, from: file(folder)) ?? StyleSettings()
    }

    public func save(to folder: URL = Folders.library) throws {
        try JSON.save(self, over: StyleSettings.self, to: Self.file(folder))
    }
}
