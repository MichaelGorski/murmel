import AppKit
import Carbon.HIToolbox
import MurmelCore

/// Puts text at the cursor of the app in front and takes the selected text from there, both through the clipboard.
@MainActor enum TextInserter {
    /// What the user had copied, on its way back to the clipboard.
    private static var waiting: (items: [NSPasteboardItem], count: Int, task: Task<Void, Never>)?

    /// Returns false when macOS does not let Murmel press ⌘V. The text is on the clipboard then.
    static func insert(_ passage: Passage) async -> Bool {
        guard CGPreflightPostEventAccess() else {
            copy(passage)
            return false
        }
        let previous = previous()
        copy(passage)
        if previous != nil {
            // Clipboard managers leave out entries with this mark (nspasteboard.org).
            NSPasteboard.general.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
        }
        press(key("v") ?? kVK_ANSI_V, .maskCommand)
        // The app in front reads the clipboard a moment later. There is no signal for when it is done.
        if let previous { putBack(previous, after: .milliseconds(500)) }
        return true
    }

    /// The clipboard as the user left it. Reading it without the permission would show a macOS alert after every dictation.
    private static func previous() -> [NSPasteboardItem]? {
        defer { waiting = nil }
        waiting?.task.cancel()
        // Two dictations in a row: the clipboard still holds the first one.
        if let waiting, waiting.count == NSPasteboard.general.changeCount { return waiting.items }
        return NSPasteboard.general.accessBehavior == .alwaysAllow ? copy(of: .general) : nil
    }

    private static func putBack(_ items: [NSPasteboardItem], after delay: Duration) {
        let count = NSPasteboard.general.changeCount
        let task = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            // Something the user copied in the meantime stays.
            if NSPasteboard.general.changeCount == count { restore(items) }
            waiting = nil
        }
        waiting = (items, count, task)
    }

    /// Only for this Mac: the shared clipboard of macOS would offer the text to other devices of the user.
    static func copy(_ passage: Passage) {
        NSPasteboard.general.prepareForNewContents(with: .currentHostOnly)
        NSPasteboard.general.setString(passage.plain, forType: .string)
        if let html = passage.html { NSPasteboard.general.setString(html, forType: .html) }
    }

    /// The selected text of the app in front; nil when nothing is selected or macOS does not allow it.
    static func selection() async -> String? {
        guard CGPreflightPostEventAccess() else { return nil }
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, isWaiting = waiting != nil
        let previous = previous(), before = NSPasteboard.general.changeCount
        press(key("c") ?? kVK_ANSI_C, .maskCommand)
        for _ in 0..<20 {
            try? await Task.sleep(for: .milliseconds(25))
            guard NSPasteboard.general.changeCount != before else { continue }
            let text = NSPasteboard.general.string(forType: .string), marks = NSPasteboard.general.data(forType: .init("org.chromium.web-custom-data"))
            if let previous { restore(previous) }
            return text.flatMap { isSelection($0, in: app, marks: marks) ? $0 : nil }
        }
        // Nothing was copied, so the dictation before is still in the place of what the user had copied.
        if isWaiting, let previous { restore(previous) }
        return nil
    }

    /// Code editors copy the whole line when nothing is selected. VS Code and its relatives also say so in `marks`.
    static func isSelection(_ text: String, in app: String?, marks: Data? = nil) -> Bool {
        func says(_ value: String) -> Bool { marks?.firstRange(of: Data("\"isFromEmptySelection\":\(value)".utf16.flatMap { [UInt8($0 & 0xff), UInt8($0 >> 8)] })) != nil }
        if says("true") { return false }
        if says("false") { return true }
        if AppGroup.of(app) == .code, text.hasSuffix("\n"), text.count(where: \.isNewline) == 1 { return false }
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func pressReturn() { press(kVK_Return, []) }
    static func undo() { press(key("z") ?? kVK_ANSI_Z, .maskCommand) }

    private static func restore(_ items: [NSPasteboardItem]) {
        NSPasteboard.general.prepareForNewContents(with: .currentHostOnly)
        NSPasteboard.general.writeObjects(items)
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

    /// The key that types this letter. Y and Z change places between German and English keyboards.
    static func key(_ letter: String) -> Int? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
            let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes in
            guard let layout = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            return (0..<128).first { code in
                var dead: UInt32 = 0, length = 0, characters = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(
                    layout, UInt16(code), UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead,
                    characters.count, &length, &characters)
                return status == noErr && String(utf16CodeUnits: characters, count: length) == letter
            }
        }
    }

    private static func press(_ key: Int, _ flags: CGEventFlags) {
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: down)
            event?.flags = flags
            event?.post(tap: .cgSessionEventTap)
        }
    }
}
