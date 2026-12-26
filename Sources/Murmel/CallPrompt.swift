import AppKit
import MurmelCore
import SwiftUI

/// Watches for calls and offers to take notes. It never starts a recording by itself.
@MainActor final class CallWatcher {
    private let meetings: MeetingController
    private let calendar: MeetingCalendar
    private let openWindow: () -> Void
    private var detector = CallDetector()
    private let panel = PromptPanel()
    /// Its own panel, because a warning must not replace the question whether to finish.
    private let warnings = PromptPanel(below: 130)
    private var toldAboutSilence: Meeting?
    private var refreshed = Date.distantPast
    /// Nobody speaking for this long at the beginning of a call may also mean that macOS delivers no sound.
    private static let silence: TimeInterval = 60

    init(meetings: MeetingController, calendar: MeetingCalendar, openWindow: @escaping () -> Void) {
        self.meetings = meetings
        self.calendar = calendar
        self.openWindow = openWindow
        meetings.onLoss = { [warnings] text in
            warnings.show(
                Prompt(title: "A part of the meeting is not recorded", detail: text, action: "Open Murmel", second: nil, dismiss: "OK"),
                for: .seconds(120), action: openWindow)
        }
    }

    func run() async {
        while !Task.isCancelled {
            let processes = await Task.detached { AudioProcess.current() }.value
            let event = detector.update(processes, at: ProcessInfo.processInfo.systemUptime)
            meetings.callApp = detector.app
            switch event {
            case .began(let app): began(app)
            case .ended(let app): ended(app)
            case nil: break
            }
            warnAboutSilence()
            remind()
            try? await Task.sleep(for: .seconds(2))
        }
    }

    private func began(_ app: String) {
        if let recording = meetings.recording {
            // The call came back, so the question whether to finish is out of date.
            if recording.app == app { panel.close() }
            // Somebody who starts the recording first and then joins the call means this call.
            if recording.app == nil, Date.now.timeIntervalSince(recording.start) < 300 { meetings.recording?.app = app }
            return
        }
        guard Preferences.shared.offersNotes else { return }
        panel.show(
            Prompt(
                title: "\(AppNames.name(app)) is in a call", detail: "Ask the others before you record.", action: "Take Notes",
                second: ("Copy Question", { Consent.copy() }), dismiss: "Not Now"),
            for: .seconds(45)
        ) { [meetings, openWindow] in
            Task {
                await meetings.start(app: app)
                openWindow()
            }
        }
    }

    private func remind() {
        if Date.now.timeIntervalSince(refreshed) >= 60 {
            refreshed = .now
            Task { await calendar.refresh() }
        }
        guard Preferences.shared.remindsOfMeetings, let event = calendar.due(), meetings.recording == nil, meetings.callApp == nil else { return }
        let people = event.attendees.isEmpty ? "" : " · " + event.attendees.prefix(3).formatted()
        // After joining, the call itself makes Murmel offer the notes.
        panel.show(
            Prompt(
                title: event.title.isEmpty ? "Your meeting starts" : event.title, detail: "Starts at \(event.start.formatted(date: .omitted, time: .shortened))\(people)",
                action: event.link == nil ? "Take Notes" : "Join", second: nil, dismiss: "Not Now"),
            for: .seconds(120)
        ) { [meetings, openWindow] in
            if let link = event.link { return _ = NSWorkspace.shared.open(link) }
            Task {
                await meetings.start()
                openWindow()
            }
        }
    }

    private func warnAboutSilence() {
        guard let recording = meetings.recording, recording.app != nil, !recording.hearsOthers, toldAboutSilence != recording.meeting,
            !recording.isPaused, recording.seconds() > Self.silence
        else { return }
        toldAboutSilence = recording.meeting
        warnings.show(
            Prompt(
                title: "Nothing heard from the others yet",
                detail: "If somebody is already speaking, allow Murmel under Screen & System Audio Recording.", action: "Open Settings",
                second: nil, dismiss: "OK"),
            for: .seconds(60), action: Permission.openSystemAudioSettings)
    }

    private func ended(_ app: String) {
        guard let recording = meetings.recording, recording.app == app else { return panel.close() }
        // Finishes by itself, because a forgotten recording is worse than one that has to be started again.
        panel.show(
            Prompt(title: "The call has ended", detail: "The notes are finished in a minute.", action: "Finish Now", second: nil, dismiss: "Keep Recording"),
            for: .seconds(60), actsAtTheEnd: true
        ) { [meetings] in
            if meetings.recording?.meeting == recording.meeting { meetings.stop() }
        }
    }
}

enum Consent {
    static let question = """
        Darf ich unser Gespräch für meine Notizen mitschreiben lassen? Alles bleibt auf meinem Rechner.
        May I have our conversation transcribed for my notes? Everything stays on my computer.
        """

    @MainActor static func copy() { RichText(question).copy() }
}

struct Prompt {
    let title: String
    let detail: String
    let action: String
    let second: (title: String, run: () -> Void)?
    let dismiss: String
}

struct PromptView: View {
    let prompt: Prompt
    let accept: () -> Void
    let close: () -> Void
    @State private var usedSecond = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(prompt.title).font(.headline)
                Text(prompt.detail).font(.callout).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Button(prompt.action, action: accept).buttonStyle(.borderedProminent)
                if let second = prompt.second {
                    Button(usedSecond ? "Copied" : second.title) {
                        second.run()
                        usedSecond = true
                    }
                }
                Spacer(minLength: 12)
                Button(prompt.dismiss, action: close).buttonStyle(.borderless).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 360, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .padding(10)
    }
}

/// Sits in the upper right corner and does not take the focus from the call.
@MainActor final class PromptPanel {
    private var panel: NSPanel?
    private var timer: Task<Void, Never>?
    private let offset: CGFloat

    init(below offset: CGFloat = 0) { self.offset = offset }

    func show(_ prompt: Prompt, for time: Duration, actsAtTheEnd: Bool = false, action: @escaping () -> Void) {
        close()
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        let host = NSHostingView(
            rootView: PromptView(
                prompt: prompt,
                accept: { [weak self] in
                    self?.close()
                    action()
                }, close: { [weak self] in self?.close() }))
        panel.contentView = host
        let size = host.fittingSize
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrame(
                NSRect(x: screen.maxX - size.width - 8, y: screen.maxY - size.height - 8 - offset, width: size.width, height: size.height), display: true)
        }
        panel.orderFrontRegardless()
        self.panel = panel
        timer = Task { [weak self] in
            try? await Task.sleep(for: time)
            guard !Task.isCancelled else { return }
            self?.close()
            if actsAtTheEnd { action() }
        }
    }

    func close() {
        timer?.cancel()
        panel?.close()
        panel = nil
    }
}
