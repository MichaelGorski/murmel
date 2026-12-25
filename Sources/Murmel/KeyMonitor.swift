import Carbon.HIToolbox
import CoreGraphics
import Foundation
import MurmelCore

/// Watches the right Option key in every app. It only listens: no key press is changed or held back, except Esc while
/// a dictation runs.
@MainActor final class KeyMonitor {
    var onAction: (Hotkey.Action) -> Void = { _ in }
    /// When the user last typed or clicked, in seconds since the Mac started.
    private(set) var lastInput: TimeInterval = 0
    var isHandsFree: Bool { hotkey.state == .handsFree || hotkey.state == .ending }

    private var hotkey = Hotkey()
    private var tap: CFMachPort?
    private var escape: EventHotKeyRef?
    private var escapeHandler: EventHandlerRef?
    private var releaseCheck: Timer?

    private static let key = CGKeyCode(kVK_RightOption)
    /// NX_DEVICERALTKEYMASK: the right Option key, as opposed to the left one.
    private static let keyMask: UInt64 = 0x40

    /// Returns false while Input Monitoring is not allowed.
    func start() -> Bool {
        if tap != nil { return true }
        guard CGPreflightListenEventAccess() else { return false }
        let types: [CGEventType] = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | 1 << CGEventMask($1.rawValue) }
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard
            let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: mask,
                callback: { _, type, event, context in
                    // Murmel's own ⌘V must not cancel the next dictation.
                    if event.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()) { return Unmanaged.passUnretained(event) }
                    let monitor = Unmanaged<KeyMonitor>.fromOpaque(context!).takeUnretainedValue()
                    let code = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
                    let flags = event.flags.rawValue
                    MainActor.assumeIsolated { monitor.received(type, code: code, flags: flags) }
                    return Unmanaged.passUnretained(event)
                }, userInfo: context)
        else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        self.tap = tap
        return true
    }

    /// Forgets the running dictation, for example when it could not start.
    func reset() {
        hotkey = Hotkey()
        releaseCheck?.invalidate()
        setEscape(false)
    }

    private func received(_ type: CGEventType, code: CGKeyCode, flags: UInt64) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .flagsChanged where code == Self.key:
            handle(flags & Self.keyMask != 0 ? .down : .up)
        case .flagsChanged:
            handle(.otherKey)
        case .keyDown:
            lastInput = ProcessInfo.processInfo.systemUptime
            handle(Int(code) == kVK_Escape ? .escape : .otherKey)
        default:
            lastInput = ProcessInfo.processInfo.systemUptime
        }
    }

    private func handle(_ event: Hotkey.Event) {
        let action = hotkey.handle(event, at: ProcessInfo.processInfo.systemUptime)
        if case .down = event, action == .start { watchForLostRelease() }
        if case .holding = hotkey.state {} else { releaseCheck?.invalidate() }
        setEscape(hotkey.state != .idle)
        if let action { onAction(action) }
    }

    /// The release can get lost, for example while macOS shows a password field. Then recording would never end.
    private func watchForLostRelease() {
        releaseCheck?.invalidate()
        // Only a Mac that reports the key as pressed now can report its release later.
        guard CGEventSource.keyState(.hidSystemState, key: Self.key) else { return }
        releaseCheck = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                if !CGEventSource.keyState(.hidSystemState, key: Self.key) { self?.handle(.up) }
            }
        }
    }

    /// Takes Esc away from the app in front, but only during a dictation.
    private func setEscape(_ active: Bool) {
        if active, escape == nil {
            if escapeHandler == nil {
                var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
                InstallEventHandler(
                    GetApplicationEventTarget(),
                    { _, _, context in
                        let monitor = Unmanaged<KeyMonitor>.fromOpaque(context!).takeUnretainedValue()
                        MainActor.assumeIsolated { monitor.handle(.escape) }
                        return noErr
                    }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &escapeHandler)
            }
            let id = EventHotKeyID(signature: 0x4D52_4D4C, id: 1)  // "MRML"
            RegisterEventHotKey(UInt32(kVK_Escape), 0, id, GetApplicationEventTarget(), 0, &escape)
        } else if !active, let registered = escape {
            UnregisterEventHotKey(registered)
            escape = nil
        }
    }
}
