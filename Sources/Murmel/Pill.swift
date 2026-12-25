import AppKit
import SwiftUI

/// What the pill at the bottom of the screen shows.
enum PillContent: Equatable {
    case recording(handsFree: Bool)
    case working
    case message(String)
}

@MainActor @Observable final class PillModel {
    var content = PillContent.working
    /// Loudness of the last moments, 0 to 1, newest last.
    var levels = [Float](repeating: 0, count: 18)

    func add(level: Float) {
        levels.removeFirst()
        levels.append(level)
    }
}

struct PillView: View {
    let model: PillModel

    var body: some View {
        HStack(spacing: 8) {
            switch model.content {
            case .recording(let handsFree):
                HStack(spacing: 2.5) {
                    ForEach(model.levels.indices, id: \.self) { index in
                        Capsule().frame(width: 2.5, height: 3 + 17 * CGFloat(model.levels[index]))
                    }
                }
                .foregroundStyle(.primary)
                .frame(height: 20)
                .animation(.linear(duration: 0.1), value: model.levels)
                .accessibilityLabel("Recording")
                if handsFree {
                    Text("tap ⌥ to finish").font(.caption).foregroundStyle(.secondary)
                }
            case .working:
                ProgressView().controlSize(.small).accessibilityLabel("Writing")
            case .message(let text):
                Text(text).font(.callout)
            }
        }
        .padding(.horizontal, 16)
        .frame(minWidth: 64, minHeight: 36)
        .glassEffect(.regular, in: .capsule)
        .padding(12)
        .fixedSize()
    }
}

/// A small panel that never takes the focus from the app in front.
@MainActor final class Pill {
    let model = PillModel()
    private lazy var panel: NSPanel = {
        let panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.contentView = NSHostingView(rootView: PillView(model: model))
        return panel
    }()
    private var pending: Task<Void, Never>?

    /// `delay` keeps the pill away when the key was only pressed to type a character such as "@".
    func show(_ content: PillContent, after delay: Duration = .zero) {
        pending?.cancel()
        pending = Task {
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            if case .recording = content, !panel.isVisible { model.levels = model.levels.map { _ in 0 } }
            model.content = content
            place()
            panel.orderFrontRegardless()
            guard case .message = content else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { panel.orderOut(nil) }
        }
    }

    func hide() {
        pending?.cancel()
        panel.orderOut(nil)
    }

    private func place() {
        panel.contentView?.layoutSubtreeIfNeeded()
        let size = panel.contentView?.fittingSize ?? .zero
        // The screen with the keyboard focus.
        guard let screen = NSScreen.main?.visibleFrame else { return }
        panel.setFrame(
            NSRect(x: screen.midX - size.width / 2, y: screen.minY + 16, width: size.width, height: size.height), display: true)
    }
}
