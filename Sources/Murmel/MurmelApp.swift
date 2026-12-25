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

    let engines = Engines()
    private var dictation: DictationController?

    func start() async {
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
        MenuBarExtra("Murmel", systemImage: "waveform") { MenuContent(model: delegate.model) }
        Window("Permissions", id: "permissions") { PermissionsView() }
            .windowResizability(.contentSize)
            .defaultLaunchBehavior(Permission.missing.isEmpty ? .suppressed : .presented)
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !Permission.missing.isEmpty { NSApp.activate() }
        Task { await model.start() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

struct MenuContent: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        switch model.status {
        case .loading: Text("Loading models…")
        case .ready: Text(model.hearsKey ? "Hold right ⌥ and speak" : "Permission missing")
        case .failed(let reason): Text(reason)
        }
        Divider()
        if !model.dictations.isEmpty {
            Section("Copy again") {
                ForEach(model.dictations.prefix(5)) { dictation in
                    Button(dictation.text.count > 48 ? dictation.text.prefix(47) + "…" : dictation.text) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(dictation.text, forType: .string)
                    }
                }
            }
            Divider()
        }
        Button("Edit Dictionary…") {
            let list = WordList()
            try? list.createIfMissing()
            NSWorkspace.shared.open(list.file)
        }
        Button("Permissions…") {
            openWindow(id: "permissions")
            NSApp.activate()
        }
        Toggle("Open at Login", isOn: $opensAtLogin)
            .onChange(of: opensAtLogin) { _, wanted in
                try? wanted ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                opensAtLogin = SMAppService.mainApp.status == .enabled
            }
        Divider()
        Button("Quit Murmel") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
