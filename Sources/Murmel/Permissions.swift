import AVFoundation
import AppKit
import CoreGraphics
import EventKit
import SwiftUI

/// What macOS has to allow before dictation works. Nothing is requested before the user presses the button.
enum Permission: CaseIterable, Identifiable {
    case microphone, keyboard, insertion, clipboard, calendar

    var id: Self { self }

    var title: String {
        switch self {
        case .microphone: "Microphone"
        case .keyboard: "Dictation key"
        case .insertion: "Insert text"
        case .clipboard: "Keep the clipboard (optional)"
        case .calendar: "Calendar (optional)"
        }
    }

    /// For the list of what is still to do.
    var shortTitle: String {
        switch self {
        case .microphone: "Allow the microphone"
        case .keyboard: "Allow the dictation key"
        case .insertion: "Allow inserting text"
        case .clipboard: "Keep the clipboard"
        case .calendar: "Connect the calendar"
        }
    }

    @MainActor var reason: String {
        switch self {
        case .microphone: "Records while you hold the key."
        case .keyboard: "Notices \(Preferences.shared.dictationKey.symbol) in every app (Input Monitoring)."
        case .insertion: "Pastes the text at the cursor (Accessibility)."
        case .clipboard: "Puts back what you had copied. Choose “Allow” for Murmel under Paste from Other Apps."
        case .calendar: "Gives your notes a title and names, and reminds you when a meeting starts."
        }
    }

    var isGranted: Bool {
        switch self {
        case .microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .keyboard: CGPreflightListenEventAccess()
        case .insertion: CGPreflightPostEventAccess()
        case .clipboard: NSPasteboard.general.accessBehavior == .alwaysAllow
        case .calendar: MeetingCalendar.isGranted
        }
    }

    /// Asks once; after a refusal only System Settings can change it.
    @MainActor func request() async {
        switch self {
        case .microphone:
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
            } else {
                Self.openSettings("Privacy_Microphone")
            }
        case .keyboard:
            if !CGRequestListenEventAccess() { Self.openSettings("Privacy_ListenEvent") }
        case .insertion:
            if !CGRequestPostEventAccess() { Self.openSettings("Privacy_Accessibility") }
        case .clipboard:
            // macOS lists an app under this setting only after it has read the clipboard once.
            _ = NSPasteboard.general.string(forType: .string)
            Self.openSettings("Privacy_Pasteboard")
        case .calendar:
            if EKEventStore.authorizationStatus(for: .event) == .notDetermined {
                _ = try? await EKEventStore().requestFullAccessToEvents()
            } else {
                Self.openSettings("Privacy_Calendars")
            }
        }
    }

    /// macOS asks for this one itself at the first meeting and offers no way to look it up.
    static func openSystemAudioSettings() { openSettings("Privacy_ScreenCapture") }

    static func openKeyboardSettings() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!) }

    private static func openSettings(_ pane: String) {
        NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(pane)")!)
    }

    /// Without these, no dictation works.
    static let required: [Permission] = [.microphone, .keyboard, .insertion]
    static var missing: [Permission] { required.filter { !$0.isGranted } }
    static var granted: Set<Permission> { Set(allCases.filter(\.isGranted)) }
}

extension View {
    /// Keeps `value` up to date, because macOS sends no notification when a permission changes.
    func watchesPermissions<Value: Equatable>(_ value: Binding<Value>, _ read: @escaping () -> Value) -> some View {
        task {
            while !Task.isCancelled {
                let now = read()
                if now != value.wrappedValue { value.wrappedValue = now }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}
