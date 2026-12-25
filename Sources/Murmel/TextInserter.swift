import AppKit
import Carbon.HIToolbox

/// Puts text at the cursor of the app in front, by pasting it.
@MainActor enum TextInserter {
    /// Returns false when macOS does not let Murmel press ⌘V. The text is on the clipboard then.
    static func insert(_ text: String) async -> Bool {
        let clipboard = NSPasteboard.general
        let mayPaste = CGPreflightPostEventAccess()
        // Reading the clipboard without this permission would show a macOS alert after every dictation.
        let previous = mayPaste && clipboard.accessBehavior == .alwaysAllow ? copy(of: clipboard) : nil

        copy(text)
        guard mayPaste else { return false }
        if previous != nil {
            // Clipboard managers leave out entries with this mark (nspasteboard.org).
            clipboard.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
        }
        let written = clipboard.changeCount
        pressPaste()

        if let previous {
            // The app in front reads the clipboard a moment later. There is no signal for when it is done.
            try? await Task.sleep(for: .milliseconds(500))
            if clipboard.changeCount == written {
                clipboard.prepareForNewContents(with: .currentHostOnly)
                clipboard.writeObjects(previous)
            }
        }
        return true
    }

    /// Only for this Mac: the shared clipboard of macOS would offer the text to other devices of the user.
    static func copy(_ text: String) {
        NSPasteboard.general.prepareForNewContents(with: .currentHostOnly)
        NSPasteboard.general.setString(text, forType: .string)
    }

    private static func copy(of clipboard: NSPasteboard) -> [NSPasteboardItem] {
        (clipboard.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
    }

    private static func pressPaste() {
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: down)
            event?.flags = .maskCommand
            event?.post(tap: .cgSessionEventTap)
        }
    }
}
