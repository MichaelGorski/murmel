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
    /// For content that `RichText` cannot hold, such as pictures.
    var copy: (() -> Void)?
    @State private var isDone = false

    var body: some View {
        Button {
            if let copy { copy() } else { text().copy() }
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
    /// Shows a copy button at the end of this paragraph while the pointer is over it, and "Copy" in its menu. With `edit`
    /// and `remove`, the user can also change it there.
    func copyable(_ title: String = "Copy", edit: (() -> Void)? = nil, remove: (() -> Void)? = nil, _ text: @escaping () -> RichText) -> some View {
        modifier(Copyable(title: title, edit: edit, remove: remove, text: text))
    }
}

private struct Copyable: ViewModifier {
    let title: String
    let edit: (() -> Void)?
    let remove: (() -> Void)?
    let text: () -> RichText
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .topTrailing) {
                // Over the text and not beside it, so that a narrow column keeps its width.
                if isHovered {
                    HStack(spacing: 0) {
                        if let edit { Button("Correct", systemImage: "pencil", action: edit).help("Correct") }
                        CopyButton(title: title, text: text)
                    }
                    .labelStyle(.iconOnly).buttonStyle(.quiet).font(.system(size: 11.5))
                    .background(Theme.card, in: .rect(cornerRadius: 8)).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.line) }
                    .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
                    .offset(x: 4, y: -5)
                }
            }
            .contentShape(.rect)
            .onHover { isHovered = $0 }
            .contextMenu {
                Button(title, systemImage: "square.on.square") { text().copy() }
                if let edit { Button("Correct…", systemImage: "pencil", action: edit) }
                if let remove { Button("Remove", systemImage: "trash", role: .destructive, action: remove) }
            }
            .accessibilityAction(named: title) { text().copy() }
    }
}
