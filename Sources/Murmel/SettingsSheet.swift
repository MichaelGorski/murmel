import MurmelCore
import ServiceManagement
import SwiftUI

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, shortcuts, dictation, meetings, permissions, data, help

    var id: Self { self }
    var name: String { self == .data ? "Data and Privacy" : rawValue.capitalized }
    var symbol: String {
        switch self {
        case .general: "slider.horizontal.3"
        case .shortcuts: "command"
        case .dictation: "waveform"
        case .meetings: "person.wave.2"
        case .permissions: "hand.raised"
        case .data: "lock.shield"
        case .help: "questionmark.circle"
        }
    }
}

/// The settings over the window, with their own sidebar.
struct SettingsSheet: View {
    let model: AppModel
    @State var page: SettingsPage

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Settings").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary).padding(EdgeInsets(top: 4, leading: 9, bottom: 6, trailing: 0))
                ForEach(SettingsPage.allCases) { item in
                    let isSelected = item == page
                    Button { page = item } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.symbol).font(.system(size: 13)).frame(width: 18)
                            Text(item.name).font(.system(size: 13, weight: .medium))
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 9).frame(height: 32)
                        .background(Theme.ink.opacity(isSelected ? 0.09 : 0), in: .rect(cornerRadius: 9)).contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(isSelected ? .isSelected : [])
                }
                Spacer()
                Text("Murmel \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")").font(.system(size: 11.5)).foregroundStyle(.tertiary).padding(.leading, 9)
            }
            .padding(12).frame(width: 190).background(Theme.desk)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Text(page.name).font(Theme.heading).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button("Done") { model.settings = nil }.buttonStyle(.ink).keyboardShortcut(.defaultAction)
                    }
                    switch page {
                    case .general: GeneralSettings(model: model)
                    case .shortcuts: ShortcutSettings(model: model)
                    case .dictation: DictationSettings(model: model)
                    case .meetings: MeetingSettings(preferences: model.preferences)
                    case .permissions: PermissionSettings()
                    case .data: DataSettings(model: model)
                    case .help: HelpPage(model: model)
                    }
                }
                .padding(EdgeInsets(top: 24, leading: 28, bottom: 28, trailing: 28))
            }
            .id(page)
        }
        .frame(width: 780, height: 560)
        .background(Theme.page).foregroundStyle(Theme.ink).tint(Theme.accent)
        // Esc closes a sheet only if a button says so.
        .background { Button("Close") { model.settings = nil }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
    }
}

/// Settings that belong together, one below the other with thin lines between them.
struct SettingsGroup<Content: View>: View {
    var title: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary) }
            VStack(spacing: 0) {
                Group(subviews: content) { views in
                    ForEach(views) { view in
                        if view.id != views.first?.id { Theme.line.frame(height: 1) }
                        view
                    }
                }
            }
            .padding(.horizontal, 16).card()
        }
    }
}

struct SettingRow<Control: View>: View {
    let title: String
    var detail = ""
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13.5, weight: .medium))
                if !detail.isEmpty { Text(detail).font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            control
        }
        .padding(.vertical, 11).frame(minHeight: 48)
    }
}

/// A row that is only on or off.
private struct SwitchRow: View {
    let title: String
    var detail = ""
    @Binding var isOn: Bool

    var body: some View { SettingRow(title: title, detail: detail) { Switch(isOn: $isOn, label: title) } }
}

private struct GeneralSettings: View {
    let model: AppModel
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        @Bindable var preferences = model.preferences
        SettingsGroup {
            SettingRow(title: "Appearance") {
                Picker("Appearance", selection: $preferences.look) { ForEach(Preferences.Look.allCases, id: \.self) { Text($0.rawValue.capitalized) } }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            SwitchRow(title: "Open at login", detail: "Murmel waits in the menu bar.", isOn: Binding(get: { opensAtLogin }, set: { wanted in
                try? wanted ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                opensAtLogin = SMAppService.mainApp.status == .enabled
            }))
        }
        SettingsGroup(title: "Bar") {
            SwitchRow(title: "Always show the bar", detail: "Without it, the bar comes only while something is recorded or written.", isOn: $preferences.showsBar)
            SettingRow(title: "Place", detail: "You can also drag the bar to another edge of the screen.") {
                Picker("Place", selection: $preferences.barEdge) { ForEach(Preferences.BarEdge.allCases, id: \.self) { Text($0.rawValue.capitalized) } }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
        }
        SettingsGroup(title: "Hints") {
            SettingRow(title: "Hints at the top of the pages", detail: "Brings back the ones you closed.") {
                Button("Show Again") { preferences.closedBanners = [] }.buttonStyle(.soft).disabled(preferences.closedBanners.isEmpty)
            }
        }
    }
}

private struct ShortcutSettings: View {
    let model: AppModel

    var body: some View {
        @Bindable var preferences = model.preferences
        SettingsGroup(title: "Dictation") {
            SettingRow(title: "Speak", detail: "Hold it while you speak. To speak hands-free, tap it\(preferences.dictationKey == .function ? " or press fn and Space" : ""), and tap again at the end.") {
                Picker("Speak", selection: $preferences.dictationKey) { ForEach(DictationKey.allCases, id: \.self) { Text($0.name) } }.labelsHidden().fixedSize()
            }
            SettingRow(title: "Cancel") { KeyCaps(["esc"]) }
            row(.handsFree)
            row(.command)
            row(.pasteLast)
            row(.copyLast)
        }
        if preferences.dictationKey == .function, !model.ownsGlobe {
            SettingsGroup {
                SettingRow(title: "macOS answers fn as well", detail: "Set “Press 🌐 key to” to “Do Nothing”, or the emoji window opens too.") {
                    Button("Open Settings", action: Permission.openKeyboardSettings).buttonStyle(.soft)
                }
            }
        }
        SettingsGroup(title: "Notes and meetings") {
            row(.note)
            row(.meeting)
        }
        SettingsGroup(title: "Transforms") {
            ForEach(model.language.transforms) { row(.transform($0.id)) }
            row(.changes)
        }
        Button("Reset All Shortcuts", systemImage: "arrow.counterclockwise") { model.language.resetShortcuts() }.buttonStyle(.soft)
    }

    private func row(_ action: ShortcutAction) -> some View {
        SettingRow(title: action.name(model), detail: action.detail) { ShortcutField(model: model, action: action) }
    }
}

/// Which model turns speech into text. One that is not on this Mac cannot be chosen, because the app has no network.
private struct SpeechModelRow: View {
    let models: [SpeechEngine.Model]
    @Binding var selection: SpeechEngine.Model

    var body: some View {
        SettingRow(title: "Speech model", detail: detail) {
            Picker("Speech model", selection: $selection) {
                ForEach(models, id: \.self) { model in
                    let isInstalled = model.isInstalled()
                    Text(isInstalled ? model.name : "\(model.name) (not installed)").tag(model).selectionDisabled(!isInstalled)
                }
            }
            .labelsHidden().fixedSize()
        }
    }

    /// Measured, see docs/benchmarks.md.
    private var detail: String {
        switch selection {
        case .tiny: "The fastest and smallest. About 9 of 100 words are wrong."
        case .nano: "A little slower. About 4 of 100 words are wrong."
        case .large: "The most accurate, and the slowest. About 3 of 100 words are wrong."
        }
    }
}

private struct DictationSettings: View {
    let model: AppModel
    @State private var devices: [InputDevice] = []

    var body: some View {
        @Bindable var preferences = model.preferences
        SettingsGroup(title: "Speech") {
            SpeechModelRow(models: SpeechEngine.Model.allCases, selection: $preferences.speechModel)
        }
        SettingsGroup(title: "Sound") {
            SettingRow(title: "Microphone", detail: missing ? "It is not connected, so Murmel uses the one of the Mac." : "Also for meetings.") {
                Picker("Microphone", selection: $preferences.microphone) {
                    Text("Same as the Mac").tag("")
                    ForEach(devices) { Text($0.name).tag($0.id) }
                    if missing { Text("Not connected").tag(preferences.microphone) }
                }
                .labelsHidden().frame(maxWidth: 230, alignment: .trailing)
            }
            SwitchRow(title: "Sounds", detail: "At the start and at the end. Never in a meeting.", isOn: $preferences.playsSounds)
            SwitchRow(title: "Mute the Mac while you speak", detail: "Music and videos go on without sound. Calls stay audible.", isOn: $preferences.mutesSound)
        }
        SettingsGroup(title: "Text") {
            SwitchRow(title: "Learn new words", detail: "When you correct a dictation, the new names go into the dictionary.", isOn: $preferences.learnsWords)
            SettingRow(title: "Run a transform", detail: "After every dictation. Takes one to three seconds longer.") {
                Picker("Run a transform", selection: $preferences.autoTransform) {
                    Text("None").tag(UUID?.none)
                    Divider()
                    ForEach(model.language.transforms) { Text($0.name).tag(Optional($0.id)) }
                }
                .labelsHidden().fixedSize()
            }
            SettingRow(title: "Cleanup and tone", detail: "How much Murmel changes, and how it writes where.") {
                Button("Open Style") {
                    model.settings = nil
                    model.show(.style)
                }
                .buttonStyle(.soft)
            }
        }
        .task { devices = await Task.detached { InputDevice.all() }.value }
    }

    private var missing: Bool { !devices.isEmpty && !model.preferences.microphone.isEmpty && !devices.contains { $0.id == model.preferences.microphone } }
}

private struct MeetingSettings: View {
    @Bindable var preferences: Preferences

    var body: some View {
        SettingsGroup {
            SwitchRow(title: "Offer notes when a call starts", detail: "Murmel never records by itself.", isOn: $preferences.offersNotes)
            SwitchRow(title: "Remind me when a meeting starts", detail: "One minute before, for events in your calendar.", isOn: $preferences.remindsOfMeetings)
            SwitchRow(title: "Next meeting in the menu bar", isOn: $preferences.showsNextMeeting)
        }
        SettingsGroup(title: "Afterwards") {
            SpeechModelRow(models: SpeechEngine.Model.forMeetings, selection: $preferences.meetingModel)
            SettingRow(title: "Language of the summary") {
                Picker("Language", selection: $preferences.summaryLanguage) {
                    Text("As spoken").tag("")
                    Text("German").tag("German")
                    Text("English").tag("English")
                }
                .labelsHidden().fixedSize()
            }
            SwitchRow(title: "Keep the sound", detail: "About 12 MB per hour. Needed to play a passage again.", isOn: $preferences.keepsSound)
        }
        SettingsGroup(title: "Ask first") {
            SettingRow(title: "Question to the others", detail: "In many countries, recording a conversation needs the consent of everyone.") {
                CopyButton(title: "Copy", showsTitle: true) { RichText(Consent.question) }.buttonStyle(.soft)
            }
        }
    }
}

struct PermissionSettings: View {
    @State private var granted = Permission.granted

    var body: some View {
        SettingsGroup {
            ForEach(Permission.allCases) { permission in
                SettingRow(title: permission.title, detail: permission.reason) {
                    if granted.contains(permission) {
                        Label("Allowed", systemImage: "checkmark.circle.fill").font(.system(size: 12.5)).foregroundStyle(Theme.accent)
                    } else {
                        Button("Allow…") { Task { await permission.request() } }.buttonStyle(.ink)
                    }
                }
            }
            SettingRow(title: "Sound of the Mac", detail: "For the others in a call. macOS asks at the first meeting; nobody can look it up.") {
                Button("Open Settings", action: Permission.openSystemAudioSettings).buttonStyle(.soft)
            }
        }
        .watchesPermissions($granted) { Permission.granted }
    }
}

private struct DataSettings: View {
    let model: AppModel
    @State private var size: Int64?

    var body: some View {
        @Bindable var preferences = model.preferences
        SettingsGroup {
            SettingRow(title: "Nothing leaves this Mac", detail: "Murmel has no permission for the network, so macOS blocks every connection. Speech and texts are worked on by models on this Mac.") {
                Image(systemName: "lock.fill").foregroundStyle(Theme.accent).accessibilityHidden(true)
            }
            SettingRow(title: "Your files", detail: "Documents/Murmel" + (size.flatMap { $0 == 0 ? nil : ", \($0.formatted(.byteCount(style: .file)))" } ?? "") + ". Plain files that you can open, copy and back up.") {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.library]) }.buttonStyle(.soft)
            }
        }
        SettingsGroup(title: "Dictations") {
            SettingRow(title: "Keep the recordings", detail: "To play them and to write them again. Cancelled ones always stay for two weeks.") {
                Picker("Keep the recordings", selection: Binding(get: { preferences.soundDays }, set: keep)) {
                    Text("Not at all").tag(0)
                    Text("1 day").tag(1)
                    Text("2 weeks").tag(14)
                    Text("3 months").tag(90)
                }
                .labelsHidden().fixedSize()
            }
            SettingRow(title: "Delete the recordings", detail: count(model.history.sounds.count, "recording") + ". The texts stay.") {
                Button("Delete…") {
                    if confirm("Delete all recordings of dictations?", "The texts stay. The recordings are removed for good.") { model.history.deleteSounds() }
                }
                .buttonStyle(.soft).disabled(model.history.sounds.isEmpty)
            }
            SettingRow(title: "Delete all dictations", detail: count(model.history.dictations.count, "dictation") + ". Meetings and notes stay.") {
                Button("Delete…") {
                    if confirm("Delete all dictations?", "\(count(model.history.dictations.count, "text")) and all recordings of dictations are removed for good.") { model.deleteDictations() }
                }
                .buttonStyle(.soft).disabled(model.history.dictations.isEmpty)
            }
        }
        .task { size = await Task.detached { [library = model.library] in Self.size(of: library) }.value }
    }

    /// A shorter time removes recordings at once, so it asks first.
    private func keep(_ days: Int) {
        let old = model.history.old(keeping: days).count
        guard old == 0 || confirm("Delete \(count(old, "recording")) now?", "The texts stay. Recordings that are older than you want are removed for good.") else { return }
        model.preferences.soundDays = days
        model.history.clean(keeping: days)
    }

    private func count(_ number: Int, _ name: String) -> String { number == 1 ? "1 \(name)" : "\(number.formatted()) \(name)s" }

    private func confirm(_ question: String, _ text: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = question
        alert.informativeText = text
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    nonisolated private static func size(of folder: URL) -> Int64 {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.totalFileAllocatedSizeKey])
        var size: Int64 = 0
        while let file = files?.nextObject() as? URL { size += Int64((try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0) }
        return size
    }
}

private struct HelpPage: View {
    let model: AppModel

    private struct Item: Identifiable {
        let id: String
        let text: String
    }

    var body: some View {
        let key = model.preferences.dictationKey.symbol, shortcuts = model.language.shortcuts
        let command = shortcuts[.command]?.label ?? "the shortcut for “Edit by voice”"
        SettingsGroup(title: "Speaking") {
            ForEach([
                Item(id: "Dictate", text: "Hold \(key), speak, let go. The text appears where the cursor is."),
                Item(id: "Hands-free", text: "Tap \(key)\(model.preferences.dictationKey == .function ? " or press fn and Space" : ""), speak as long as you like, tap again. The bar can pause it. After a minute of silence it ends by itself."),
                Item(id: "Cancel", text: "Esc, or ✕ on the bar. “Undo” brings the text back."),
                Item(id: "Signs", text: "Say “new line”, “new paragraph”, “bullet point”, or “press enter” after a short pause. In German: „neue Zeile“, „neuer Absatz“, „Aufzählungspunkt“, „Enter drücken“."),
                Item(id: "Correct yourself", text: "“On Tuesday, no, on Wednesday” becomes “on Wednesday”."),
            ]) { row($0) }
        }
        SettingsGroup(title: "Notes") {
            row(Item(id: "Speak a note", text: "Press \(shortcuts[.note]?.label ?? "the shortcut") or the note on the bar, and speak. The words become a new note, whatever app is in front. Press again to finish."))
            row(Item(id: "Go on speaking", text: "“Speak” at the bottom of a note adds to it at the cursor."))
        }
        SettingsGroup(title: "Changing text") {
            row(Item(id: "Edit by voice", text: "Select a text, hold \(command) and say what should happen, for example “make this shorter”. Without a selection, Murmel writes something new."))
            row(Item(id: "Transforms", text: "Select a text and press the keys of a transform. ⌘Z brings the old text back."))
        }
        SettingsGroup(title: "If something does not work") {
            row(Item(id: "The key does nothing", text: "Look under Permissions, and under Shortcuts whether another app uses the same keys. After an update of macOS, turn Murmel off and on again under Input Monitoring in the System Settings."))
            row(Item(id: "“Copied. Press ⌘V”", text: "Another app was in front, or macOS does not let Murmel paste. The text is in the clipboard."))
            row(Item(id: "The others are missing in a meeting", text: "Allow Murmel under Screen & System Audio Recording in the System Settings."))
            row(Item(id: "A name is always wrong", text: "Put it into the dictionary, or correct it in the list on Home. Murmel learns it."))
        }
    }

    private func row(_ item: Item) -> some View { SettingRow(title: item.id, detail: item.text) { EmptyView() } }
}
