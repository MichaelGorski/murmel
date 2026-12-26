import AppKit
import Carbon.HIToolbox
import CoreGraphics
import MurmelCore
import Synchronization
import os

/// Watches the dictation key in every app. It only listens: no key press is changed or held back, except Esc while a
/// dictation runs.
@MainActor final class KeyMonitor {
    var onAction: (Hotkey.Action) -> Void = { _ in }
    /// Esc while nothing is recorded, but something else can be stopped.
    var onEscape: () -> Void = {}
    /// Clicks on Murmel's own bar do not move the cursor in the app in front.
    var isOwnClick: () -> Bool = { false }
    /// When the user last typed or clicked, in seconds since the Mac started.
    private(set) var lastInput: TimeInterval = 0
    var isHandsFree: Bool { hotkey.state == .handsFree || hotkey.state == .ending }
    /// Keeps Esc while a text is being written.
    var needsEscape = false { didSet { setEscape(hotkey.state != .idle || needsEscape) } }
    /// The key the user chose. Asked every time, so that a new one works at once.
    var chosen: () -> DictationKey = { .rightOption }
    private var key: DictationKey { chosen() }
    /// Pressing a shortcut of Murmel does not move the cursor either.
    var isOwnShortcut: (CGKeyCode, UInt64) -> Bool = { _, _ in false }

    /// Seconds since the Mac started. Tests have a clock of their own.
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    private var hotkey = Hotkey()
    /// Started by a shortcut, whose own keys come and go in any order.
    private var isShortcut = false
    private var tap: CFMachPort?
    private let escape: HotkeyCenter?
    private(set) var hasEscape = false
    private var releaseCheck: Timer?

    /// Tests leave Esc to the app in front.
    init(escape: HotkeyCenter? = HotkeyCenter()) { self.escape = escape }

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
                    // A held key repeats itself.
                    if type == .keyDown, event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return Unmanaged.passUnretained(event) }
                    let monitor = Unmanaged<KeyMonitor>.fromOpaque(context!).takeUnretainedValue()
                    let code = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
                    let flags = event.flags.rawValue
                    MainActor.assumeIsolated { monitor.received(type, code: code, flags: flags) }
                    return Unmanaged.passUnretained(event)
                }, userInfo: context)
        else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        self.tap = tap
        log.notice("Listens for \(self.key.symbol, privacy: .public)")
        return true
    }

    /// Forgets the running dictation, for example when it could not start.
    func reset() {
        hotkey = Hotkey()
        isShortcut = false
        releaseCheck?.invalidate()
        setEscape(needsEscape)
    }

    func received(_ type: CGEventType, code: CGKeyCode, flags: UInt64) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .flagsChanged where code == key.code:
            guard flags & key.mask != 0 else { return handle(.up) }
            // Together with another modifier it is a shortcut and not a dictation.
            if hotkey.state == .idle, flags & key.others != 0 { return }
            log.notice("Heard \(self.key.symbol, privacy: .public)")
            handle(.down)
        case .flagsChanged:
            handle(.otherKey)
        case .keyDown where code == GlobeFilter.globe:
            break
        case .keyDown where key == .function && hotkey.state != .idle && GlobeFilter.isSpace(code, flags):
            handle(.toggle)
        case .keyDown:
            if !isOwnShortcut(code, flags) { lastInput = now() }
            handle(Int(code) == kVK_Escape ? .escape : .otherKey)
        default:
            if !isOwnClick() { lastInput = now() }
        }
    }

    /// Also for the bar and for shortcuts, which start and end a dictation like the key does.
    func handle(_ event: Hotkey.Event) {
        if case .escape = event, hotkey.state == .idle { return needsEscape ? onEscape() : () }
        if case .otherKey = event, isShortcut { return }
        let action = hotkey.handle(event, at: now())
        if case .down = event, action == .start, !isShortcut { watchForLostRelease() }
        if case .holding = hotkey.state {} else { releaseCheck?.invalidate() }
        if hotkey.state == .idle { isShortcut = false }
        setEscape(hotkey.state != .idle || needsEscape)
        if let action { onAction(action) }
    }

    /// A shortcut that is held or tapped like the key.
    func handle(shortcut press: HotkeyCenter.Press) {
        if hotkey.state == .idle, press == .down { isShortcut = true }
        handle(press == .down ? .down : .up)
    }

    /// The release can get lost, for example while macOS shows a password field. Then recording would never end.
    private func watchForLostRelease() {
        releaseCheck?.invalidate()
        let code = key.code
        // Only a Mac that reports the key as pressed now can report its release later.
        guard CGEventSource.keyState(.hidSystemState, key: code) else { return }
        releaseCheck = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                if !CGEventSource.keyState(.hidSystemState, key: code) { self?.handle(.up) }
            }
        }
    }

    /// Takes Esc away from the app in front, but only as long as there is something to cancel.
    private func setEscape(_ active: Bool) {
        guard active != hasEscape else { return }
        hasEscape = active
        escape?.register(active ? [(KeyCombo(code: UInt16(kVK_Escape), modifiers: [], key: "⎋"), { [weak self] in if $0 == .down { self?.handle(.escape) } })] : [])
    }
}

private let log = Logger(subsystem: "Murmel", category: "keys")

/// While fn is the dictation key, macOS must not answer it as well: when fn comes up, macOS makes a key of its own out of
/// it, which opens the emoji window. This one is held back, and so is the space of fn+Space.
///
/// Every key waits for the answer, so it comes from a thread that has nothing else to do.
final class GlobeFilter: Sendable {
    /// What macOS makes out of fn.
    static let globe: CGKeyCode = 179

    static func isSpace(_ code: CGKeyCode, _ flags: UInt64) -> Bool {
        let flags = CGEventFlags(rawValue: flags)
        return Int(code) == kVK_Space && flags.contains(.maskSecondaryFn) && flags.isDisjoint(with: [.maskControl, .maskAlternate, .maskShift, .maskCommand])
    }

    static func holdsBack(_ code: CGKeyCode, _ flags: UInt64) -> Bool { code == globe || isSpace(code, flags) }

    private struct State {
        var isOn = false
        nonisolated(unsafe) var tap: CFMachPort?
    }
    private let state = Mutex(State())

    /// Off for every other dictation key: then no key has to wait.
    func turn(on isOn: Bool) {
        state.withLock {
            $0.isOn = isOn
            if let tap = $0.tap { CGEvent.tapEnable(tap: tap, enable: isOn) }
        }
    }

    /// Needs the permission to insert text. Returns false when macOS refuses.
    func start() -> Bool {
        let mask = [CGEventType.keyDown, .keyUp].reduce(CGEventMask(0)) { $0 | 1 << CGEventMask($1.rawValue) }
        guard
            // At the end, so that `KeyMonitor` still sees what is held back here.
            let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap, eventsOfInterest: mask,
                callback: { _, type, event, context in
                    let filter = Unmanaged<GlobeFilter>.fromOpaque(context!).takeUnretainedValue()
                    guard type == .keyDown || type == .keyUp else {
                        // macOS turned the filter off, because an answer took too long.
                        filter.state.withLock { if $0.isOn, let tap = $0.tap { CGEvent.tapEnable(tap: tap, enable: true) } }
                        return Unmanaged.passUnretained(event)
                    }
                    let code = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
                    guard GlobeFilter.holdsBack(code, event.flags.rawValue) else { return Unmanaged.passUnretained(event) }
                    if type == .keyDown { log.notice("Held back \(code == GlobeFilter.globe ? "the emoji window" : "a space", privacy: .public)") }
                    return nil
                }, userInfo: Unmanaged.passRetained(self).toOpaque()),
            let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        else {
            log.error("macOS refused the filter for fn")
            return false
        }
        state.withLock {
            $0.tap = tap
            CGEvent.tapEnable(tap: tap, enable: $0.isOn)
        }
        nonisolated(unsafe) let keys = source
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), keys, .commonModes)
            CFRunLoopRun()
        }
        thread.name = "Murmel fn"
        thread.qualityOfService = .userInteractive
        thread.start()
        return true
    }
}

extension DictationKey {
    var code: CGKeyCode {
        switch self {
        case .rightOption: CGKeyCode(kVK_RightOption)
        case .rightCommand: CGKeyCode(kVK_RightCommand)
        case .rightControl: CGKeyCode(kVK_RightControl)
        case .function: CGKeyCode(kVK_Function)
        }
    }

    /// NX_DEVICERALTKEYMASK and so on: the right key, as opposed to the left one.
    var mask: UInt64 {
        switch self {
        case .rightOption: 0x40
        case .rightCommand: 0x10
        case .rightControl: 0x2000
        case .function: CGEventFlags.maskSecondaryFn.rawValue
        }
    }

    /// The flags of all modifiers that this key does not set itself.
    var others: UInt64 {
        let own: CGEventFlags =
            switch self {
            case .rightOption: .maskAlternate
            case .rightCommand: .maskCommand
            case .rightControl: .maskControl
            case .function: .maskSecondaryFn
            }
        return ([CGEventFlags.maskAlternate, .maskCommand, .maskControl, .maskShift].filter { $0 != own }).reduce(0) { $0 | $1.rawValue }
    }
}
