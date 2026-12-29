import MurmelCore
import SwiftUI

/// What the user set. Kept by macOS for this app; everything the user wrote is a file in the library instead.
@MainActor @Observable final class Preferences {
    enum Look: String, CaseIterable {
        case system, light, dark

        var appearance: NSAppearance? {
            switch self {
            case .system: nil
            case .light: NSAppearance(named: .aqua)
            case .dark: NSAppearance(named: .darkAqua)
            }
        }
    }

    /// Where the bar sits on the screen.
    enum BarEdge: String, CaseIterable { case bottom, left, right }

    static let shared = Preferences(.standard)
    @ObservationIgnored private let defaults: UserDefaults

    init(_ defaults: UserDefaults) {
        self.defaults = defaults
        func read<Value>(_ key: String, _ standard: Value) -> Value { defaults.object(forKey: key) as? Value ?? standard }
        look = Look(rawValue: read("look", "")) ?? .system
        dictationKey = DictationKey(rawValue: read("dictationKey", "")) ?? .function
        speechModel = SpeechEngine.Model(rawValue: read("speechModel", "")) ?? .nano
        microphone = read("microphone", "")
        playsSounds = read("playsSounds", true)
        mutesSound = read("mutesSound", false)
        soundDays = read("soundDays", 14)
        learnsWords = read("learnsWords", true)
        autoTransform = UUID(uuidString: read("autoTransform", ""))
        showsBar = read("showsBar", true)
        barEdge = BarEdge(rawValue: read("barEdge", "")) ?? .bottom
        meetingModel = SpeechEngine.Model(rawValue: read("meetingModel", "")) ?? .large
        keepsSound = read("keepsSound", true)
        offersNotes = read("offersNotes", true)
        remindsOfMeetings = read("remindsOfMeetings", true)
        showsNextMeeting = read("showsNextMeeting", false)
        summaryLanguage = read("summaryLanguage", "")
        closedBanners = Set(read("closedBanners", [String]()))
    }

    var look: Look {
        didSet {
            defaults.set(look.rawValue, forKey: "look")
            NSApp.appearance = look.appearance
        }
    }

    // Dictation
    var dictationKey: DictationKey { didSet { defaults.set(dictationKey.rawValue, forKey: "dictationKey") } }
    /// Also writes the live captions of a meeting.
    var speechModel: SpeechEngine.Model { didSet { defaults.set(speechModel.rawValue, forKey: "speechModel") } }
    /// The id of an `InputDevice`; empty for the one macOS uses.
    var microphone: String { didSet { defaults.set(microphone, forKey: "microphone") } }
    var playsSounds: Bool { didSet { defaults.set(playsSounds, forKey: "playsSounds") } }
    var mutesSound: Bool { didSet { defaults.set(mutesSound, forKey: "mutesSound") } }
    /// How long the sound of a dictation stays; 0 for not at all.
    var soundDays: Int { didSet { defaults.set(soundDays, forKey: "soundDays") } }
    var learnsWords: Bool { didSet { defaults.set(learnsWords, forKey: "learnsWords") } }
    /// The transform that runs on every dictation.
    var autoTransform: UUID? { didSet { defaults.set(autoTransform?.uuidString ?? "", forKey: "autoTransform") } }

    // Bar
    var showsBar: Bool { didSet { defaults.set(showsBar, forKey: "showsBar") } }
    var barEdge: BarEdge { didSet { defaults.set(barEdge.rawValue, forKey: "barEdge") } }

    // Meetings
    /// One of `SpeechEngine.Model.forMeetings`, for the final transcript.
    var meetingModel: SpeechEngine.Model { didSet { defaults.set(meetingModel.rawValue, forKey: "meetingModel") } }
    var keepsSound: Bool { didSet { defaults.set(keepsSound, forKey: "keepsSound") } }
    var offersNotes: Bool { didSet { defaults.set(offersNotes, forKey: "offersNotes") } }
    var remindsOfMeetings: Bool { didSet { defaults.set(remindsOfMeetings, forKey: "remindsOfMeetings") } }
    var showsNextMeeting: Bool { didSet { defaults.set(showsNextMeeting, forKey: "showsNextMeeting") } }
    /// "German", "English", or empty for the language that was spoken.
    var summaryLanguage: String { didSet { defaults.set(summaryLanguage, forKey: "summaryLanguage") } }

    var closedBanners: Set<String> { didSet { defaults.set(closedBanners.sorted(), forKey: "closedBanners") } }
}

/// The key to hold while speaking.
enum DictationKey: String, CaseIterable {
    case function, rightOption, rightCommand, rightControl

    var name: String {
        switch self {
        case .rightOption: "Right ⌥ Option"
        case .rightCommand: "Right ⌘ Command"
        case .rightControl: "Right ⌃ Control"
        case .function: "Fn 🌐"
        }
    }
    var symbol: String {
        switch self {
        case .rightOption: "right ⌥"
        case .rightCommand: "right ⌘"
        case .rightControl: "right ⌃"
        case .function: "fn"
        }
    }
}
