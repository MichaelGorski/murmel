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

    var reason: String {
        switch self {
        case .microphone: "Records while you hold the key."
        case .keyboard: "Notices the right Option key in every app (Input Monitoring)."
        case .insertion: "Pastes the text at the cursor (Accessibility)."
        case .clipboard: "Puts back what you had copied. Choose “Allow” for Murmel under Paste from Other Apps."
        case .calendar: "Offers the title and the attendees of the event for a meeting."
        }
    }

    var isGranted: Bool {
        switch self {
        case .microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .keyboard: CGPreflightListenEventAccess()
        case .insertion: CGPreflightPostEventAccess()
        case .clipboard: NSPasteboard.general.accessBehavior == .alwaysAllow
        case .calendar: MeetingCalendar.isAllowed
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

    private static func openSettings(_ pane: String) {
        NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(pane)")!)
    }

    static var missing: [Permission] { [.microphone, .keyboard, .insertion].filter { !$0.isGranted } }
}

struct PermissionsView: View {
    @State private var granted: Set<Permission> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Murmel needs three permissions").font(.title2.weight(.semibold))
            Text("Everything stays on this Mac: macOS blocks every network connection of this app.")
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 14) {
                ForEach(Permission.allCases) { permission in
                    GridRow {
                        Image(systemName: granted.contains(permission) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(granted.contains(permission) ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
                            .imageScale(.large)
                            .accessibilityLabel(granted.contains(permission) ? "Granted" : "Missing")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(permission.title).fontWeight(.medium)
                            Text(permission.reason).font(.callout).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Allow…") { Task { await permission.request() } }
                            .opacity(granted.contains(permission) ? 0 : 1)
                            .disabled(granted.contains(permission))
                            .gridColumnAlignment(.trailing)
                    }
                }
            }
            Text("Then hold the right Option key, speak, and release it. Tap it once to speak hands-free. Esc cancels. For your first meeting, macOS asks once more for the sound of the Mac.")
                .fixedSize(horizontal: false, vertical: true)
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(width: 480)
        .task {
            // macOS sends no notification when a permission changes.
            while !Task.isCancelled {
                granted = Set(Permission.allCases.filter(\.isGranted))
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}
