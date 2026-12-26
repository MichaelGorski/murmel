import AppKit
import Carbon.HIToolbox
import Foundation
import MurmelCore
import os

/// Shortcuts that work in every app. macOS keeps them away from the app in front, so nothing is typed there.
@MainActor final class HotkeyCenter {
    enum Press { case down, up }

    private var references: [EventHotKeyRef] = []
    private var actions: [UInt32: (Press) -> Void] = [:]
    private var handler: EventHandlerRef?
    private static let signature: OSType = 0x4D52_4D4C  // "MRML"
    /// Counts over all centres, because every handler of the app sees every shortcut.
    private static var lastID: UInt32 = 0

    /// Replaces all shortcuts. Returns the ones that another app has taken. macOS only tells when Murmel wants them for
    /// itself alone; otherwise it says yes and gives the keys to the other app.
    @discardableResult func register(_ combos: [(combo: KeyCombo, action: (Press) -> Void)]) -> [KeyCombo] {
        for reference in references { UnregisterEventHotKey(reference) }
        references = []
        actions = [:]
        installHandler()
        var refused: [KeyCombo] = []
        for (combo, action) in combos {
            Self.lastID += 1
            let id = Self.lastID
            var reference: EventHotKeyRef?
            let status = RegisterEventHotKey(
                UInt32(combo.code), combo.modifiers.carbon, EventHotKeyID(signature: Self.signature, id: id), GetApplicationEventTarget(),
                OptionBits(kEventHotKeyExclusive), &reference)
            guard status == noErr, let reference else {
                Logger(subsystem: "Murmel", category: "keys").error("Shortcut \(combo.label) refused: \(status)")
                refused.append(combo)
                continue
            }
            references.append(reference)
            actions[id] = action
        }
        return refused
    }

    private func installHandler() {
        guard handler == nil else { return }
        var types = [kEventHotKeyPressed, kEventHotKeyReleased].map { EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0)) }
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                var id = EventHotKeyID()
                guard let event, let context,
                    GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr
                else { return OSStatus(eventNotHandledErr) }
                let isDown = GetEventKind(event) == UInt32(kEventHotKeyPressed)
                let center = Unmanaged<HotkeyCenter>.fromOpaque(context).takeUnretainedValue()
                return MainActor.assumeIsolated { center.handle(id, isDown ? .down : .up) } ? noErr : OSStatus(eventNotHandledErr)
            }, types.count, &types, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    private func handle(_ id: EventHotKeyID, _ press: Press) -> Bool {
        guard id.signature == Self.signature, let action = actions[id.id] else { return false }
        action(press)
        return true
    }
}

extension KeyCombo.Modifiers {
    var carbon: UInt32 {
        var flags = 0
        if contains(.control) { flags |= controlKey }
        if contains(.option) { flags |= optionKey }
        if contains(.shift) { flags |= shiftKey }
        if contains(.command) { flags |= cmdKey }
        return UInt32(flags)
    }

    init(_ flags: NSEvent.ModifierFlags) {
        self = []
        if flags.contains(.control) { insert(.control) }
        if flags.contains(.option) { insert(.option) }
        if flags.contains(.shift) { insert(.shift) }
        if flags.contains(.command) { insert(.command) }
    }
}

extension KeyCombo {
    private static let names: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Escape: "⎋", kVK_LeftArrow: "←",
        kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10",
        kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19",
        kVK_F20: "F20",
    ]

    /// What the user pressed in the field for a new shortcut.
    init?(_ event: NSEvent) {
        let key = Self.names[Int(event.keyCode)] ?? event.charactersIgnoringModifiers.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        guard !key.isEmpty else { return nil }
        self.init(code: event.keyCode, modifiers: .init(event.modifierFlags), key: key)
    }
}
