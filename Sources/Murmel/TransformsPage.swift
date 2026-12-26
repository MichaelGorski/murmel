import MurmelCore
import SwiftUI

/// Requests for selected text, built in and own ones.
struct TransformsPage: View {
    let model: AppModel
    @State private var edited: Transform?

    var body: some View {
        @Bindable var preferences = model.preferences
        let shortcuts = model.language.shortcuts
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader(title: "Transforms") {
                    if let combo = shortcuts[.changes] {
                        HStack(spacing: 7) {
                            KeyCaps(combo)
                            Text("shows the last changes").font(.system(size: 12.5)).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8).frame(height: 32).background(Theme.soft, in: .rect(cornerRadius: 9))
                    }
                }
                Banner(id: "transforms", headline: "Rewrite text *anywhere* you write", text: "Select text in any app and press the keys of a transform. Murmel replaces it, and ⌘Z brings the old text back.")
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Run after every dictation").font(.system(size: 13.5, weight: .semibold))
                        Text("Takes one to three seconds longer.").font(.system(size: 12.5)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("Transform", selection: Binding(get: { preferences.autoTransform ?? model.language.transforms.first?.id }, set: { preferences.autoTransform = $0 })) {
                        ForEach(model.language.transforms) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .labelsHidden().fixedSize().disabled(preferences.autoTransform == nil)
                    Switch(isOn: Binding(
                        get: { model.language.transform(preferences.autoTransform) != nil },
                        set: { preferences.autoTransform = $0 ? model.language.transforms.first?.id : nil }), label: "Run after every dictation")
                }
                HStack {
                    Text("Your transforms").font(Theme.heading)
                    Spacer()
                    Button("Reset Built-in", systemImage: "arrow.counterclockwise") { model.language.resetTransforms() }.buttonStyle(.quiet).font(.system(size: 13))
                    Button("Create New") { edited = Transform(name: "", detail: "", prompt: "") }.buttonStyle(.ink)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12, alignment: .top)], spacing: 12) {
                    ForEach(model.language.transforms) { transform in
                        let combo = shortcuts[.transform(transform.id)]
                        TransformCard(transform: transform, combo: combo, isTaken: combo.map(model.refused.contains) == true) { edited = transform }
                            .contextMenu {
                                Button("Change…", systemImage: "pencil") { edited = transform }
                                Button("Remove", systemImage: "trash", role: .destructive) { model.language.remove(transform) }
                            }
                    }
                    Button { edited = Transform(name: "", detail: "", prompt: "") } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Image(systemName: "plus").font(.system(size: 12, weight: .semibold)).frame(width: 26, height: 26).background(Theme.soft, in: .circle).padding(.bottom, 8)
                            Text("Create your own").font(.system(size: 13.5, weight: .semibold))
                            Text("Write what should happen to a text").font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
                        }
                        .padding(18).frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading).card().contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                TryTransform(model: model)
            }
            .pageWidth()
        }
        .sheet(item: $edited) { TransformEditor(model: model, transform: $0) }
    }
}

private struct TransformCard: View {
    let transform: Transform
    let combo: KeyCombo?
    /// Another app has the keys.
    let isTaken: Bool
    let edit: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: edit) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    if let combo { KeyCaps(combo) } else { Text("No shortcut").font(.system(size: 11.5)).foregroundStyle(.tertiary) }
                    if isTaken { Text("Taken by another app").font(.system(size: 11.5)).foregroundStyle(Theme.orange).lineLimit(1) }
                }
                .frame(height: 26).padding(.bottom, 8)
                Text(transform.name).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                Text(transform.detail.isEmpty ? transform.prompt : transform.detail).font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
            }
            .padding(18).frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
            .card()
            .overlay(alignment: .topTrailing) {
                Image(systemName: "pencil").font(.system(size: 12)).foregroundStyle(.secondary).padding(14).opacity(isHovered ? 1 : 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { isHovered = $0 }
    }
}

private struct TransformEditor: View {
    let model: AppModel
    @State var transform: Transform

    var body: some View {
        let canSave = !transform.name.trimmingCharacters(in: .whitespaces).isEmpty && !transform.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        EditorSheet(title: model.language.transform(transform.id) == nil ? "New Transform" : transform.name, canSave: canSave) {
            model.language.save(transform)
        } content: {
            LabeledField("Name", text: $transform.name, prompt: "Make it friendly")
            LabeledField("In one line", text: $transform.detail, prompt: "What the card says")
            VStack(alignment: .leading, spacing: 5) {
                Text("What should happen to the text").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                TextEditor(text: $transform.prompt).font(Theme.body).scrollContentBackground(.hidden).padding(6).frame(height: 150)
                    .background(Theme.page, in: .rect(cornerRadius: 9)).overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.line) }
            }
            HStack {
                Text("Shortcut").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                ShortcutField(model: model, action: .transform(transform.id))
            }
        }
        // Cancelled: the keys are free again.
        .onDisappear { if model.language.transform(transform.id) == nil { try? model.language.set(nil, for: .transform(transform.id)) } }
    }
}

/// The page itself is an app where a transform can be tried.
private struct TryTransform: View {
    let model: AppModel
    @State private var text = "hey thomas, ich wollt mal fragen ob du das angebot schon hast weil ich bräuchte das eigentlich bis freitag"
    @State private var changes: [TextChange] = []
    @State private var isWorking = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Try it here").font(.system(size: 14, weight: .semibold))
            TextField("Any text", text: $text, axis: .vertical).textFieldStyle(.plain).font(Theme.body).lineSpacing(3).lineLimit(2...8).padding(11)
                .background(Theme.page, in: .rect(cornerRadius: 10)).overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line) }
            FlowLayout(spacing: 8) {
                ForEach(model.language.transforms) { transform in Button(transform.name) { run(transform) }.buttonStyle(.soft).disabled(isWorking || text.isEmpty) }
            }
            if isWorking {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("The first time takes three seconds longer.").foregroundStyle(.secondary)
                }
                .font(.system(size: 12.5))
            }
            if let problem { Text(problem).font(Theme.body).foregroundStyle(Theme.orange) }
            if !changes.isEmpty, !isWorking { ChangeText(changes: changes) }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).card()
    }

    private func run(_ transform: Transform) {
        let before = text
        isWorking = true
        problem = nil
        Task {
            defer { isWorking = false }
            do {
                let after = try await Rewriter.run(transform.prompt, on: before, engine: model.engines.large())
                changes = TextChange.between(before, after)
                model.transformer.show(.init(before: before, after: after, transform: transform))
            } catch { problem = error.localizedDescription }
        }
    }
}

/// Old and new text in one: what went is struck through, what came is marked.
struct ChangeText: View {
    let changes: [TextChange]

    var body: some View {
        Text(changes.reduce(AttributedString()) { result, change in
            var piece = AttributedString(change.text)
            switch change {
            case .same: break
            case .removed:
                piece.strikethroughStyle = .single
                piece.foregroundColor = Theme.red.opacity(0.75)
            case .added:
                piece.foregroundColor = Theme.accent
                piece.backgroundColor = Theme.accent.opacity(0.10)
            }
            return result + piece
        })
        .font(Theme.body).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The window that compares the last change with the text before.
struct ChangesWindow: View {
    let model: AppModel
    @State private var shows = Side.changes
    @State private var problem: String?

    enum Side { case changes, before, after }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let change = model.transformer.change {
                HStack {
                    Text(change.transform.name).font(Theme.title)
                    Spacer()
                    CopyButton(title: "Copy Result", showsTitle: true) { RichText(change.after) }.buttonStyle(.ink)
                }
                Tabs(selection: $shows, items: [(.changes, "Changes"), (.after, "New"), (.before, "Before")])
                ScrollView {
                    switch shows {
                    case .changes: ChangeText(changes: TextChange.between(change.before, change.after))
                    case .after: plain(change.after)
                    case .before: plain(change.before)
                    }
                }
                if let problem { Text(problem).font(Theme.body).foregroundStyle(Theme.orange) }
                HStack(spacing: 8) {
                    Button("Try Again", systemImage: "arrow.clockwise") { again(change.transform) }.buttonStyle(.soft)
                    Menu("Use Another") {
                        ForEach(model.language.transforms) { transform in Button(transform.name) { again(transform) } }
                        Divider()
                        Menu("On the Result") { ForEach(model.language.transforms) { transform in Button(transform.name) { again(transform, further: true) } } }
                    }
                    .menuStyle(.button).buttonStyle(.soft).fixedSize()
                    if model.transformer.isWorking { ProgressView().controlSize(.small) }
                    Spacer()
                }
                .disabled(model.transformer.isWorking)
            } else {
                EmptyNote(title: "No changes yet", symbol: "wand.and.sparkles", text: "Select text in any app and press the keys of a transform.")
                Spacer()
            }
        }
        .padding(EdgeInsets(top: 34, leading: 24, bottom: 20, trailing: 24))
        .frame(minWidth: 460, minHeight: 340)
        .background(Theme.page).foregroundStyle(Theme.ink).tint(Theme.accent)
    }

    private func plain(_ text: String) -> some View {
        Text(text).font(Theme.body).lineSpacing(4).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func again(_ transform: Transform, further: Bool = false) {
        Task { problem = await model.transformer.again(with: transform, further: further) }
    }
}
