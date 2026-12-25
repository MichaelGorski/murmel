import AppKit
import MurmelCore
import ServiceManagement
import SwiftUI
import os

@MainActor @Observable final class AppModel {
    enum Status: Equatable {
        case loading, ready
        case failed(String)
    }

    private(set) var status = Status.loading
    private(set) var dictations: [Dictation] = []
    /// False until macOS lets Murmel notice the dictation key.
    private(set) var hearsKey = false

    /// Counts up to ask for the main window; only a SwiftUI view can open it.
    private(set) var windowRequests = 0

    var page: Page? = .home
    var search = ""
    /// A project that was just made and still has to get its name.
    var namesProject: Project.ID?

    let engines: Engines
    let meetings: MeetingController
    let projects: Projects
    private var dictation: DictationController?
    private var calls: CallWatcher?

    init(library: URL = Folders.library, dictations: [Dictation] = []) {
        engines = Engines()
        meetings = MeetingController(engines: engines, library: library.appending(path: "Meetings", directoryHint: .isDirectory))
        projects = Projects(library: library)
        self.dictations = dictations
        meetings.onTrash = { [projects] in projects.move([.meeting($0.folder.lastPathComponent)], to: nil) }
    }

    /// Everything in the library.
    var entries: [LibraryEntry] { meetings.entries.map(LibraryEntry.meeting) + dictations.map(LibraryEntry.dictation) }

    func show(_ page: Page) {
        search = ""
        meetings.selection = nil
        self.page = page
    }

    func createProject(with dropped: [Dropped] = []) {
        guard let project = projects.create() else { return }
        projects.drop(dropped, on: project)
        namesProject = project.id
        show(.project(project.id))
    }

    func requestWindow() { windowRequests += 1 }

    func start() async {
        dictations = await Task.detached { DictationLog().all() }.value
        await meetings.load()
        let calls = CallWatcher(meetings: meetings) { [weak self] in self?.requestWindow() }
        self.calls = calls
        Task { await calls.run() }
        dictation = DictationController(engines: engines) { [weak self] in self?.dictations.insert($0, at: 0) }
        Task {
            // Works without a restart as soon as the permission is there.
            while dictation?.listen() == false { try? await Task.sleep(for: .seconds(1)) }
            hearsKey = true
        }
        let start = ContinuousClock.now
        do {
            try await engines.warmUp()
            status = .ready
            Logger(subsystem: "Murmel", category: "app").notice("Ready after \(ContinuousClock.now - start, privacy: .public)")
        } catch {
            status = .failed(error.localizedDescription)
            Logger(subsystem: "Murmel", category: "app").error("Not ready: \(error.localizedDescription, privacy: .public)")
        }
    }
}

struct MurmelApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra { MenuContent(model: delegate.model) } label: { MenuLabel(model: delegate.model) }
        Window("Murmel", id: "main") {
            MainWindow(model: delegate.model)
                // With an open window, Murmel appears in the Dock and in the app switcher.
                .onAppear { NSApp.setActivationPolicy(.regular) }
                .onDisappear { NSApp.setActivationPolicy(.accessory) }
        }
        .defaultSize(width: 1080, height: 700)
        .defaultLaunchBehavior(.suppressed)
        Window("Permissions", id: "permissions") { PermissionsView() }
            .windowResizability(.contentSize)
            .defaultLaunchBehavior(Permission.missing.isEmpty ? .suppressed : .presented)
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A second copy would insert every dictation twice and work on the recording of the first one.
        let copies = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
        let start = NSRunningApplication.current.launchDate ?? .now
        if let other = copies.first(where: { $0 != .current && ($0.launchDate ?? .distantPast) < start }) {
            other.activate()
            return NSApp.terminate(nil)
        }
        if !Permission.missing.isEmpty { NSApp.activate() }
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

private struct MenuLabel: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: model.meetings.recording == nil ? "waveform" : "record.circle")
            .accessibilityLabel(model.meetings.recording == nil ? "Murmel" : "Murmel is recording a meeting")
            .onChange(of: model.windowRequests) {
                openWindow(id: "main")
                NSApp.activate()
            }
    }
}

struct MenuContent: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var offersNotes = Preferences.offersNotes
    @State private var keepsSound = Preferences.keepsSound

    var body: some View {
        switch model.status {
        case .loading: Text("Loading models…")
        case .ready: Text(model.hearsKey ? "Hold right ⌥ and speak" : "Permission missing")
        case .failed(let reason): Text(reason)
        }
        Divider()
        if model.meetings.recording == nil {
            Button("Start Meeting") {
                Task {
                    await model.meetings.start()
                    if model.meetings.recording != nil { show("main") }
                }
            }
        } else {
            Button("Finish Meeting") { model.meetings.stop() }
        }
        Button("Open Murmel") { show("main") }.keyboardShortcut("o")
        Divider()
        if !model.dictations.isEmpty {
            Section("Copy again") {
                ForEach(model.dictations.prefix(5)) { dictation in
                    Button(dictation.text.count > 48 ? dictation.text.prefix(47) + "…" : dictation.text) { RichText(dictation.text).copy() }
                }
            }
            Divider()
        }
        Button("Edit Dictionary…") {
            let list = WordList()
            try? list.createIfMissing()
            NSWorkspace.shared.open(list.file)
        }
        Button("Permissions…") { show("permissions") }
        Toggle("Offer Notes When a Call Starts", isOn: $offersNotes).onChange(of: offersNotes) { Preferences.offersNotes = $1 }
        Toggle("Keep the Sound of Meetings", isOn: $keepsSound).onChange(of: keepsSound) { Preferences.keepsSound = $1 }
        Toggle("Open at Login", isOn: $opensAtLogin)
            .onChange(of: opensAtLogin) { _, wanted in
                try? wanted ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                opensAtLogin = SMAppService.mainApp.status == .enabled
            }
        Divider()
        Button("Quit Murmel") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    private func show(_ window: String) {
        openWindow(id: window)
        NSApp.activate()
    }
}
