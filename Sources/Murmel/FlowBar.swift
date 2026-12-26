import AppKit
import MurmelCore
import SwiftUI

/// Where the bar stands and where it goes when somebody drags it.
enum BarPlace {
    static let size = CGSize(width: 480, height: 120)
    private static let gap: CGFloat = 6

    /// The frame of the window, which is larger than the bar and invisible around it.
    static func frame(_ edge: Preferences.BarEdge, in screen: CGRect) -> CGRect {
        let origin: CGPoint =
            switch edge {
            case .bottom: CGPoint(x: screen.midX - size.width / 2, y: screen.minY + gap)
            case .left: CGPoint(x: screen.minX + gap, y: screen.midY - size.height / 2)
            case .right: CGPoint(x: screen.maxX - size.width - gap, y: screen.midY - size.height / 2)
            }
        return CGRect(origin: origin, size: size)
    }

    /// The edge that is closest to the pointer.
    static func edge(at point: CGPoint, in screen: CGRect) -> Preferences.BarEdge {
        let distances: [(Preferences.BarEdge, CGFloat)] = [(.bottom, point.y - screen.minY), (.left, point.x - screen.minX), (.right, screen.maxX - point.x)]
        return distances.min { $0.1 < $1.1 }!.0
    }

    /// `rect` counts from the top left corner of the window, a screen from the bottom left.
    static func onScreen(_ rect: CGRect, window: CGRect) -> CGRect {
        CGRect(x: window.minX + rect.minX, y: window.maxY - rect.maxY, width: rect.width, height: rect.height)
    }
}

/// The window of the bar. It never takes the focus, and everything around the bar lets clicks through.
@MainActor final class FlowBar {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }
    private final class Host: NSHostingView<FlowBarView> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    private let model: AppModel
    private let panel: Panel
    private var zones: NSPanel?
    private var monitors: [Any] = []
    /// The visible part, in the coordinates of the window.
    private var visible = CGRect.zero
    private var isDragging = false
    private var screen: NSScreen?

    init(model: AppModel) {
        self.model = model
        panel = Panel(contentRect: CGRect(origin: .zero, size: BarPlace.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.contentView = Host(
            rootView: FlowBarView(
                model: model, onFrame: { [weak self] in self?.visible = $0; self?.pointerMoved() }, onDrag: { [weak self] in self?.dragged(isOver: $0) },
                onEdge: { [weak self] in self?.place() }))
        model.dictation.keys.isOwnClick = { [weak self] in self?.isPointerOnBar ?? false }
        place()
        panel.orderFrontRegardless()
        let moved: (NSEvent) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.pointerMoved() } }
        // The global one sees the pointer over other apps, the local one over Murmel itself.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: moved) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { moved($0); return $0 }) { monitors.append(local) }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }
    }

    private var isPointerOnBar: Bool {
        !visible.isEmpty && BarPlace.onScreen(visible, window: panel.frame).insetBy(dx: -5, dy: -5).contains(NSEvent.mouseLocation)
    }

    private func pointerMoved() {
        guard !isDragging else { return }
        let isOver = isPointerOnBar
        if panel.ignoresMouseEvents == isOver { panel.ignoresMouseEvents = !isOver }
        if model.bar.isHovered != isOver { model.bar.isHovered = isOver }
        // The bar is where the user is, but does not jump away in the middle of something.
        if !isOver, model.bar.content == .resting, let now = Self.screenWithPointer, now != screen { place() }
    }

    private static var screenWithPointer: NSScreen? { NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } }

    private func place() {
        screen = Self.screenWithPointer ?? NSScreen.main
        guard let screen else { return }
        panel.setFrame(BarPlace.frame(model.preferences.barEdge, in: screen.visibleFrame), display: true)
    }

    private func dragged(isOver: Bool) {
        guard let screen = Self.screenWithPointer ?? screen else { return }
        let pointer = NSEvent.mouseLocation, edge = BarPlace.edge(at: pointer, in: screen.visibleFrame)
        guard isOver else {
            isDragging = true
            let bar = BarPlace.onScreen(visible, window: panel.frame)
            panel.setFrameOrigin(CGPoint(x: panel.frame.minX + pointer.x - bar.midX, y: panel.frame.minY + pointer.y - bar.midY))
            return showZones(edge, on: screen)
        }
        isDragging = false
        zones?.close()
        zones = nil
        model.preferences.barEdge = edge
        place()
        pointerMoved()
    }

    /// Shows where the bar can go.
    private func showZones(_ edge: Preferences.BarEdge, on screen: NSScreen) {
        if zones?.frame != screen.visibleFrame {
            zones?.close()
            let panel = NSPanel(contentRect: screen.visibleFrame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = .statusBar
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.ignoresMouseEvents = true
            panel.isReleasedWhenClosed = false
            panel.orderFrontRegardless()
            self.panel.orderFrontRegardless()
            zones = panel
        }
        zones?.contentView = NSHostingView(rootView: BarZones(chosen: edge))
    }
}

private struct BarZones: View {
    let chosen: Preferences.BarEdge

    var body: some View {
        ZStack {
            zone(.bottom, CGSize(width: 220, height: 46)).frame(maxHeight: .infinity, alignment: .bottom)
            zone(.left, CGSize(width: 46, height: 220)).frame(maxWidth: .infinity, alignment: .leading)
            zone(.right, CGSize(width: 46, height: 220)).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(8).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func zone(_ edge: Preferences.BarEdge, _ size: CGSize) -> some View {
        let isChosen = edge == chosen
        return Capsule().fill(Theme.teal.opacity(isChosen ? 0.45 : 0.14))
            .overlay { Capsule().strokeBorder(.white.opacity(isChosen ? 0.9 : 0.4), style: .init(lineWidth: 1.5, dash: isChosen ? [] : [5, 4])) }
            .frame(width: size.width, height: size.height)
    }
}

// MARK: What the bar shows

struct FlowBarView: View {
    let model: AppModel
    /// The visible part; empty while the bar is hidden.
    var onFrame: (CGRect) -> Void = { _ in }
    /// True at the end of a drag.
    var onDrag: (Bool) -> Void = { _ in }
    var onEdge: () -> Void = {}
    @State private var hiddenUntil: Date?
    /// What the button under the pointer does.
    @State private var hint: String?

    private var bar: BarModel { model.bar }
    private var edge: Preferences.BarEdge { model.preferences.barEdge }
    private var recording: MeetingController.Recording? { model.meetings.recording }
    private var isHidden: Bool { bar.content == .resting && recording == nil && (!model.preferences.showsBar || hiddenUntil != nil) }

    private var alignment: Alignment {
        switch edge {
        case .bottom: .bottom
        case .left: .leading
        case .right: .trailing
        }
    }

    var body: some View {
        ZStack(alignment: alignment) {
            Color.clear
            if !isHidden {
                VStack(spacing: 7) {
                    if let hint, bar.isHovered, bar.content == .resting {
                        Text(hint).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white).padding(.horizontal, 9).frame(height: 23)
                            .background(Theme.navy.opacity(0.94), in: .capsule).fixedSize().allowsHitTesting(false).transition(.opacity)
                    }
                    capsule
                }
            }
        }
        .frame(width: BarPlace.size.width, height: BarPlace.size.height)
        .animation(.snappy(duration: 0.18), value: bar.content)
        .animation(.snappy(duration: 0.18), value: bar.isHovered)
        .animation(.snappy(duration: 0.18), value: bar.isHandsFree)
        .onChange(of: isHidden) { if isHidden { onFrame(.zero) } }
        .onChange(of: edge, onEdge)
        .onChange(of: bar.isHovered) { if !bar.isHovered { hint = nil } }
        .task(id: hiddenUntil) {
            guard let hiddenUntil else { return }
            try? await Task.sleep(for: .seconds(max(0, hiddenUntil.timeIntervalSinceNow)))
            if !Task.isCancelled { self.hiddenUntil = nil }
        }
        .environment(\.colorScheme, .dark)
    }

    private var capsule: some View {
        content
            .barShape(line: isSmall ? 0.35 : 0.16)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onFrame($0) }
            .simultaneousGesture(DragGesture(minimumDistance: 8, coordinateSpace: .global).onChanged { _ in onDrag(false) }.onEnded { _ in onDrag(true) })
            .contextMenu { menu }
            .padding(6)
    }

    /// Only a line at the edge of the screen.
    private var isSmall: Bool { bar.content == .resting && !bar.isHovered && recording == nil }

    @ViewBuilder private var content: some View {
        switch bar.content {
        case .resting:
            if bar.isHovered { controls }
            else if let recording { meeting(recording) }
            else {
                Color.clear.frame(width: edge == .bottom ? 46 : 9, height: edge == .bottom ? 9 : 46).accessibilityLabel("Murmel")
            }
        case .recording: SpeakingControls(model: model)
        case .working(let text):
            HStack(spacing: 9) {
                ProgressView().controlSize(.small).tint(.white)
                Text(text).font(.system(size: 12.5, weight: .medium))
            }
            .padding(.horizontal, 15).frame(height: 38)
        case .message(let text):
            HStack(spacing: 10) {
                Text(text).font(.system(size: 12.5, weight: .medium)).lineLimit(2).frame(maxWidth: 250).fixedSize(horizontal: true, vertical: false)
                ForEach(bar.actions) { action in
                    Button(action: action.run) {
                        Text(action.title).font(.system(size: 12, weight: .semibold)).padding(.horizontal, 11).frame(height: 26).background(.white.opacity(0.18), in: .capsule).contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.leading, 16).padding(.trailing, bar.actions.isEmpty ? 16 : 7).frame(height: 40)
        }
    }

    // MARK: Resting

    private var controls: some View {
        let shortcuts = model.language.shortcuts
        return HStack(spacing: 3) {
            if let recording {
                meeting(recording).padding(.leading, -2)
                button(recording.isPaused ? "Resume the meeting" : "Pause the meeting", recording.isPaused ? "play.fill" : "pause.fill") { model.meetings.togglePause() }
                button("Finish the meeting" + label(shortcuts[.meeting]), "stop.fill", color: Theme.red) { model.meetings.stop() }
                Rectangle().fill(.white.opacity(0.2)).frame(width: 1, height: 18).padding(.horizontal, 3)
            }
            button("Speak: hold \(model.preferences.dictationKey.symbol), or click" + label(shortcuts[.handsFree]), "mic.fill") { model.dictation.toggle() }
            Menu {
                ForEach(model.language.transforms) { transform in
                    Button(transform.name + label(shortcuts[.transform(transform.id)])) { model.transformer.run(transform) }
                }
                Divider()
                Button("Show the Last Changes" + label(shortcuts[.changes])) { model.perform(.changes) }
            } label: { Image(systemName: "wand.and.sparkles").font(.system(size: 13, weight: .medium)).frame(width: 32, height: 32).contentShape(.circle) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("Transforms")
                .onHover { if $0 { hint = "Rewrite the selected text" } }
            button("Speak a note" + label(shortcuts[.note]), "note.text.badge.plus") { model.speakNote() }
            if recording == nil { button("Record a meeting" + label(shortcuts[.meeting]), "record.circle") { model.toggleMeeting() } }
        }
        .padding(4)
    }

    private func label(_ combo: KeyCombo?) -> String { combo.map { "   \($0.label)" } ?? "" }

    private func meeting(_ recording: MeetingController.Recording) -> some View {
        Button { openMeeting(recording) } label: {
            HStack(spacing: 7) {
                Circle().fill(recording.isPaused ? Theme.orange : Theme.red).frame(width: 8, height: 8)
                RecordingTime(recording: recording).font(.system(size: 12.5, weight: .medium))
            }
            .padding(.horizontal, 13).frame(height: 30).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { if $0 { hint = "Open the meeting" } }
    }

    private func openMeeting(_ recording: MeetingController.Recording) {
        model.meetings.selection = recording.meeting.folder
        model.requestWindow()
    }

    private func button(_ title: String, _ symbol: String, color: Color = .white, run: @escaping () -> Void) -> some View {
        BarButton(title: title, symbol: symbol, color: color, hint: $hint, run: run)
    }

    @ViewBuilder private var menu: some View {
        Button("Hide for 1 Hour") { hiddenUntil = .now.addingTimeInterval(3_600) }
        Button("Hide Always") { model.preferences.showsBar = false }
        Divider()
        Picker("Place", selection: Bindable(model.preferences).barEdge) { ForEach(Preferences.BarEdge.allCases, id: \.self) { Text($0.rawValue.capitalized) } }
        Button("Settings…") {
            model.requestWindow()
            model.settings = .general
        }
    }
}

// MARK: Speaking

/// The sign that Murmel is listening, and the buttons for it. Also at the bottom of the note that is being spoken.
struct SpeakingControls: View {
    let model: AppModel
    @State private var hint: String?

    var body: some View {
        let bar = model.bar
        HStack(spacing: 10) {
            if bar.isHandsFree { BarButton(title: "Cancel", symbol: "xmark", hint: $hint) { model.dictation.cancel() } }
            switch bar.purpose {
            case .command: Label("Edit", systemImage: "wand.and.sparkles").font(.system(size: 12, weight: .medium))
            case .note: Label("Note", systemImage: "note.text").font(.system(size: 12, weight: .medium))
            case .text, nil: EmptyView()
            }
            HStack(spacing: 2.5) {
                ForEach(bar.levels.indices, id: \.self) { index in
                    Capsule().fill(bar.isPaused ? .white.opacity(0.35) : Theme.aqua).frame(width: 3, height: 4 + 22 * CGFloat(bar.isPaused ? 0 : bar.levels[index]))
                }
            }
            .frame(height: 26).animation(.linear(duration: 0.08), value: bar.levels).accessibilityLabel("Murmel is listening")
            if bar.isHandsFree {
                Text(RecordingTime.text(bar.seconds)).font(.system(size: 12.5, weight: .medium).monospacedDigit())
                BarButton(title: bar.isPaused ? "Resume" : "Pause", symbol: bar.isPaused ? "play.fill" : "pause.fill", hint: $hint) { model.dictation.togglePause() }
                BarButton(title: "Finish", symbol: "checkmark", color: Theme.navy, fill: Theme.aqua, hint: $hint) { model.dictation.toggle() }
            }
        }
        .padding(.horizontal, bar.isHandsFree ? 5 : 16).frame(height: 42)
    }
}

struct BarButton: View {
    let title: String
    let symbol: String
    var color = Color.white
    var fill = Color.clear
    /// The title of the button under the pointer.
    @Binding var hint: String?
    let run: () -> Void

    var body: some View {
        Button(action: run) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(color).frame(width: 32, height: 32)
                .background(fill == .clear && hint == title ? .white.opacity(0.14) : fill, in: .circle).contentShape(.circle)
        }
        .buttonStyle(.plain).onHover { if $0 { hint = title } else if hint == title { hint = nil } }
        .accessibilityLabel(title)
    }
}

extension View {
    /// The dark capsule of the bar.
    func barShape(line: Double = 0.16) -> some View {
        foregroundStyle(.white)
            .background(Color(red: 0.055, green: 0.085, blue: 0.135).opacity(0.96), in: .rect(cornerRadius: 22))
            .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(line)) }
            .shadow(color: .black.opacity(0.22), radius: 7, y: 2)
            .contentShape(.rect(cornerRadius: 22))
    }
}
