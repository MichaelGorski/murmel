import AppKit
import MurmelCore
import SwiftUI

struct MurmelApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        let model = delegate.model
        MenuBarExtra { MenuContent(model: model) } label: { MenuLabel(model: model) }
        Window("Murmel", id: "main") {
            MainWindow(model: model)
                // With an open window, Murmel appears in the Dock and in the app switcher.
                .onAppear { NSApp.setActivationPolicy(.regular) }
                .onDisappear { NSApp.setActivationPolicy(.accessory) }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 780)
        // The first start and a missing permission need the window; otherwise Murmel waits in the menu bar.
        .defaultLaunchBehavior(Permission.missing.isEmpty ? .suppressed : .presented)
        .commands { MainCommands(model: model) }
        WindowGroup("Note", id: "note", for: Note.ID.self) { id in NoteWindow(model: model, id: id.wrappedValue) }
            .windowStyle(.hiddenTitleBar)
            .windowLevel(.floating)
            .defaultSize(width: 420, height: 460)
            .defaultPosition(.trailing)
            .restorationBehavior(.disabled)
            .defaultLaunchBehavior(.suppressed)
            .commandsRemoved()
        Window("Last Changes", id: "changes") { ChangesWindow(model: model) }
            .windowStyle(.hiddenTitleBar)
            .windowLevel(.floating)
            .defaultSize(width: 560, height: 480)
            .restorationBehavior(.disabled)
            .defaultLaunchBehavior(.suppressed)
            .commandsRemoved()
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var bar: FlowBar?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A second copy would insert every dictation twice and work on the recording of the first one.
        let copies = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
        let start = NSRunningApplication.current.launchDate ?? .now
        if let other = copies.first(where: { $0 != .current && ($0.launchDate ?? .distantPast) < start }) {
            other.activate()
            return NSApp.terminate(nil)
        }
        NSApp.appearance = model.preferences.look.appearance
        if !Permission.missing.isEmpty { NSApp.activate() }
        bar = FlowBar(model: model)
        Task { await model.start() }
    }

    /// Opening the running app again, for example with Spotlight, shows the main window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        model.requestWindow()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        NotificationCenter.default.post(name: .saveNow, object: nil)
        model.dictation.stopForQuitting()
        model.meetings.stopForQuitting()
        // Everything is saved. A normal exit would let llama.cpp clean up while its models are still loaded or at work,
        // and it aborts then: macOS would report a crash.
        _exit(0)
    }
}

extension Notification.Name {
    /// Views save what was typed a moment ago, because the app is about to quit.
    static let saveNow = Notification.Name("Murmel.saveNow")
}

// MARK: Menus

/// The menus of the main window.
private struct MainCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .appSettings) { Button("Settings…") { open(.general) }.keyboardShortcut(",") }
        CommandGroup(replacing: .newItem) {
            Button("New Note") {
                model.requestWindow()
                if let note = model.notes.create() { model.openedNote = note.id }
            }
            .keyboardShortcut("n")
            Button("New Project") {
                model.requestWindow()
                model.createProject()
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            Divider()
            Button(model.meetings.recording == nil ? "Start Meeting" : "Finish Meeting") { model.toggleMeeting() }.keyboardShortcut("r")
        }
        CommandGroup(after: .textEditing) {
            Button("Find") {
                // In a note, ⌘F looks for words in that note.
                if let note = NSApp.keyWindow?.firstResponder as? NoteTextView { return note.find() }
                model.requestWindow()
                model.isSearching = true
            }
            .keyboardShortcut("f")
        }
        CommandGroup(before: .sidebar) {
            ForEach(Array(Page.main.enumerated()), id: \.element) { index, page in
                Button(page.name) {
                    model.requestWindow()
                    model.show(page)
                }
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
            Divider()
        }
        CommandGroup(replacing: .help) { Button("Murmel Help") { open(.help) } }
    }

    private func open(_ page: SettingsPage) {
        model.requestWindow()
        model.settings = page
    }
}

private struct MenuLabel: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let recording = model.meetings.recording
        HStack {
            Image(systemName: recording == nil ? "waveform" : recording!.isPaused ? "pause.circle" : "record.circle")
            if model.preferences.showsNextMeeting, recording == nil, let event = model.calendar.next {
                Text("\(event.title.count > 24 ? event.title.prefix(23) + "…" : event.title) \(event.distance(at: model.calendar.now))")
            }
        }
        .accessibilityLabel(recording == nil ? "Murmel" : "Murmel is recording a meeting")
        .onChange(of: model.windowRequests) { show("main") }
        .onChange(of: model.changesRequests) { show("changes") }
        .onChange(of: model.noteRequest) {
            guard let id = model.noteRequest else { return }
            openWindow(id: "note", value: id)
            if model.noteTakesFocus { NSApp.activate() }
            model.noteWindowOpened()
        }
    }

    private func show(_ window: String) {
        openWindow(id: window)
        NSApp.activate()
    }
}

struct MenuContent: View {
    let model: AppModel

    var body: some View {
        let shortcuts = model.language.shortcuts
        switch model.status {
        case .loading: Text("Loading models…")
        case .ready: Text(model.hearsKey ? "Hold \(model.preferences.dictationKey.symbol) and speak" : "Permission missing")
        case .failed(let reason): Text(reason)
        }
        Divider()
        Button("Open Murmel") { model.requestWindow() }.keyboardShortcut("o")
        Button((isSpeakingNote ? "Finish the Note" : "Speak a Note") + hint(shortcuts[.note])) { model.speakNote() }
        Button("Write a Note") { model.newNote() }
        if model.meetings.recording == nil {
            Button("Start Meeting" + hint(shortcuts[.meeting])) { model.toggleMeeting() }
        } else {
            Button("Finish Meeting" + hint(shortcuts[.meeting])) { model.meetings.stop() }
            Button(model.meetings.recording?.isPaused == true ? "Resume Meeting" : "Pause Meeting") { model.meetings.togglePause() }
        }
        let events = model.calendar.upcoming.filter { Calendar.current.isDateInToday($0.start) && $0.end > .now }.prefix(3)
        if !events.isEmpty {
            Section("Today") {
                ForEach(events) { event in
                    Button("\(event.start.formatted(date: .omitted, time: .shortened))  \(event.title)") {
                        if let link = event.link { NSWorkspace.shared.open(link) } else { model.requestWindow() }
                    }
                }
            }
        }
        let recent = model.history.dictations.filter { $0.state == nil }.prefix(5)
        if !recent.isEmpty {
            Section("Copy again") {
                ForEach(recent) { dictation in Button(dictation.text.count > 48 ? dictation.text.prefix(47) + "…" : dictation.text) { RichText(dictation.text).copy() } }
            }
        }
        Divider()
        if !model.preferences.showsBar { Button("Show the Bar") { model.preferences.showsBar = true } }
        Button("Settings…") {
            model.requestWindow()
            model.settings = .general
        }
        .keyboardShortcut(",")
        Button("Quit Murmel") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    private var isSpeakingNote: Bool { if case .note = model.bar.purpose { true } else { false } }

    /// Only shown here: the shortcut itself works in every app already.
    private func hint(_ combo: KeyCombo?) -> String { combo.map { "   \($0.label)" } ?? "" }
}
