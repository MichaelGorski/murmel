import MurmelCore
import SwiftUI

/// Shows the keys of an action and takes new ones.
struct ShortcutField: View {
    let model: AppModel
    let action: ShortcutAction
    @State private var problem: String?
    @State private var monitor: Any?
    private var isListening: Bool { model.recordedShortcut == action }

    var body: some View {
        let combo = model.language.shortcuts[action]
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 6) {
                Button { isListening ? stop() : listen() } label: {
                    Group {
                        if isListening { Text("Press the keys").font(.system(size: 12)).foregroundStyle(Theme.accent) }
                        else if let combo { KeyCaps(combo) }
                        else { Text("Add").font(.system(size: 12)).foregroundStyle(.secondary) }
                    }
                    .padding(.horizontal, 6).frame(minWidth: 96, minHeight: 30)
                    .background(Theme.soft, in: .rect(cornerRadius: 8))
                    .overlay { if isListening { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.accent) } }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain).help(isListening ? "Esc keeps the old keys" : "Change the shortcut")
                Button("Remove", systemImage: "xmark") { try? model.language.set(nil, for: action) }
                    .labelStyle(.iconOnly).buttonStyle(.quiet).font(.system(size: 10)).opacity(combo == nil || isListening ? 0 : 1).disabled(combo == nil)
            }
            if let text = problem ?? (combo.map(model.refused.contains) == true ? "Another app uses these keys" : nil) {
                Text(text).font(.system(size: 11.5)).foregroundStyle(Theme.orange)
            }
        }
        // Another field was clicked: this one gives the keyboard back.
        .onChange(of: isListening) { if !isListening { release() } }
        .onDisappear(perform: stop)
    }

    private func listen() {
        problem = nil
        model.recordedShortcut = action
        model.pauseShortcuts(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { take(event) }
            return nil
        }
    }

    private func take(_ event: NSEvent) {
        guard let combo = KeyCombo(event) else { return }
        // Esc alone leaves everything as it was.
        if combo.key == "⎋", combo.modifiers.isEmpty { return stop() }
        do {
            try model.language.set(combo, for: action)
            stop()
        } catch { problem = error.text(model) }
    }

    private func stop() {
        guard isListening else { return }
        model.recordedShortcut = nil
        release()
        model.pauseShortcuts(false)
    }

    private func release() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

extension Shortcuts.Problem {
    @MainActor func text(_ model: AppModel) -> String {
        switch self {
        case .needsModifier: "Hold ⌃, ⌥ or ⌘ as well"
        case .typesCharacters: "⌥ alone types characters. Add ⌃ or ⌘"
        case .belongsToTheMac: "macOS uses these keys"
        case .taken(let action): "Already used for “\(action.name(model))”"
        }
    }
}

extension ShortcutAction {
    @MainActor func name(_ model: AppModel) -> String {
        switch self {
        case .handsFree: "Speak hands-free"
        case .command: "Edit by voice"
        case .pasteLast: "Paste the last dictation"
        case .copyLast: "Copy the last dictation"
        case .note: "Speak a note"
        case .meeting: "Start or finish a meeting"
        case .changes: "Show the last changes"
        case .transform(let id): model.language.transform(id)?.name ?? "Transform"
        }
    }

    var detail: String {
        switch self {
        case .handsFree, .note: "Again to finish"
        case .command: "Hold, say what to do with the selected text, let go"
        default: ""
        }
    }
}
