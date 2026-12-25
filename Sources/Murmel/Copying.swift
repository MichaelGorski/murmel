import AppKit
import MurmelCore
import SwiftUI

extension RichText {
    /// What the user copies on purpose: formatted and plain, whatever the other app prefers.
    @MainActor func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(plain, forType: .string)
        // A single paragraph without a name in front has nothing to format, and would only bring its font along.
        if blocks.count > 1 || plain != html.replacing("<meta charset=\"utf-8\"><p>", with: "").replacing("</p>", with: "") {
            NSPasteboard.general.setString(html, forType: .html)
        }
    }
}

/// Copies and confirms with a check mark.
struct CopyButton: View {
    var title = "Copy"
    var showsTitle = false
    let text: () -> RichText
    @State private var isDone = false

    var body: some View {
        Button {
            text().copy()
            isDone = true
        } label: {
            Label(isDone ? "Copied" : title, systemImage: isDone ? "checkmark" : "square.on.square")
                .contentTransition(.symbolEffect(.replace))
                .contentShape(.rect)
        }
        .labelStyle(CopyLabelStyle(showsTitle: showsTitle))
        .help(title)
        .task(id: isDone) {
            guard isDone else { return }
            try? await Task.sleep(for: .seconds(1.5))
            isDone = false
        }
    }
}

private struct CopyLabelStyle: LabelStyle {
    let showsTitle: Bool

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.frame(width: 14, height: 14)
            if showsTitle { configuration.title }
        }
    }
}

extension View {
    /// Shows a copy button at the end of this paragraph while the pointer is over it, and "Copy" in its menu.
    func copyable(_ title: String = "Copy", _ text: @escaping () -> RichText) -> some View { modifier(Copyable(title: title, text: text)) }
}

private struct Copyable: ViewModifier {
    let title: String
    let text: () -> RichText
    @State private var isHovered = false

    func body(content: Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            content
            CopyButton(title: title, text: text)
                .buttonStyle(.plain).foregroundStyle(.secondary).font(.callout)
                .opacity(isHovered ? 1 : 0)
        }
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .contextMenu { Button(title) { text().copy() } }
        .accessibilityAction(named: title) { text().copy() }
    }
}
