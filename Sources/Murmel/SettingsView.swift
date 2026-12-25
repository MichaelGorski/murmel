import MurmelCore
import ServiceManagement
import SwiftUI

@MainActor enum Preferences {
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

    static var look: Look {
        get { UserDefaults.standard.string(forKey: "look").flatMap(Look.init) ?? .system }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: "look")
            NSApp.appearance = newValue.appearance
        }
    }
    static var keepsSound: Bool {
        get { UserDefaults.standard.object(forKey: "keepsSound") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "keepsSound") }
    }
    static var offersNotes: Bool {
        get { UserDefaults.standard.object(forKey: "offersNotes") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "offersNotes") }
    }
}

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings() }
            Tab("Permissions", systemImage: "hand.raised") { PermissionsView() }
        }
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct GeneralSettings: View {
    @State private var look = Preferences.look
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var offersNotes = Preferences.offersNotes
    @State private var keepsSound = Preferences.keepsSound

    var body: some View {
        Form {
            Section {
                Picker("Appearance", selection: $look) {
                    ForEach(Preferences.Look.allCases, id: \.self) { Text($0.rawValue.capitalized) }
                }
                .pickerStyle(.segmented)
                .onChange(of: look) { Preferences.look = $1 }
                Toggle("Open at login", isOn: $opensAtLogin)
                    .onChange(of: opensAtLogin) { _, wanted in
                        try? wanted ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                        opensAtLogin = SMAppService.mainApp.status == .enabled
                    }
            }
            Section("Dictation") {
                LabeledContent("Names and terms") {
                    Button("Edit Dictionary…") {
                        let list = WordList()
                        try? list.createIfMissing()
                        NSWorkspace.shared.open(list.file)
                    }
                }
            }
            Section("Meetings") {
                Toggle("Offer notes when a call starts", isOn: $offersNotes).onChange(of: offersNotes) { Preferences.offersNotes = $1 }
                Toggle(isOn: $keepsSound) {
                    Text("Keep the sound")
                    Text("About 12 MB per hour. Needed to play a passage again.")
                }
                .onChange(of: keepsSound) { Preferences.keepsSound = $1 }
            }
            Section {
                LabeledContent {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Folders.library]) }
                } label: {
                    Text("Your files")
                    Text("Documents/Murmel. Nothing ever leaves this Mac.")
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
    }
}
