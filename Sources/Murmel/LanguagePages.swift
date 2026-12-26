import MurmelCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: Dictionary

/// Names and terms with the right spelling.
struct DictionaryPage: View {
    let model: AppModel
    @State private var kind = Kind.all
    @State private var search = ""
    @State private var edited: Draft?
    @State private var picksFile = false
    @State private var imported: [WordEntry]?

    enum Kind { case all, words, corrections }
    struct Draft: Identifiable {
        var old: WordEntry?
        var id: String { old?.word ?? "" }
    }

    private var shown: [WordEntry] {
        // The newest ones first, like everywhere else.
        model.language.words.reversed().filter { entry in
            switch kind {
            case .all: true
            case .words: entry.wrong == nil
            case .corrections: entry.wrong != nil
            }
        }.filter { search.isEmpty || $0.word.localizedStandardContains(search) || $0.wrong?.localizedStandardContains(search) == true }
    }

    var body: some View {
        let shown = shown
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: "Dictionary") {
                    SearchField(text: $search).frame(width: 180)
                    Button("Import…", systemImage: "square.and.arrow.down") { picksFile = true }.buttonStyle(.soft).help("A table with one column (word) or two (wrong, right)")
                    Button("Add Word") { edited = Draft() }.buttonStyle(.ink)
                }
                Banner(id: "dictionary", headline: "Murmel spells it *your* way", text: "Add names and terms. When you correct a dictation in Murmel, new words are learned by themselves.")
                VStack(alignment: .leading, spacing: 14) {
                    Tabs(selection: $kind, items: [(.all, "All"), (.words, "Words"), (.corrections, "Corrections")])
                    if shown.isEmpty {
                        EmptyNote(title: search.isEmpty ? "Nothing here yet" : "Nothing found", symbol: "character.book.closed", text: search.isEmpty ? "For example the names of people, companies and products." : "No entry contains “\(search)”.")
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(shown) { entry in
                                if entry != shown.first { Theme.line.frame(height: 1).padding(.leading, 16) }
                                ListRow {
                                    HStack(spacing: 8) {
                                        if let wrong = entry.wrong {
                                            Text(wrong).foregroundStyle(.secondary)
                                            Image(systemName: "arrow.right").font(.system(size: 10)).foregroundStyle(.tertiary).accessibilityLabel("becomes")
                                        }
                                        Text(entry.word).fontWeight(.medium)
                                    }
                                } edit: { edited = Draft(old: entry) } remove: { model.language.remove([entry]) }
                            }
                        }
                        .card()
                    }
                }
            }
            .pageWidth()
        }
        .sheet(item: $edited) { draft in
            WordEditor(old: draft.old, known: Set(model.language.words)) { new in
                if let old = draft.old { model.language.replace(old, with: new) } else { model.language.add([new]) }
            }
        }
        .fileImporter(isPresented: $picksFile, allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .plainText]) { result in
            if let text = readTable(result, problem: { model.language.problem = $0 }) { imported = WordList.parse(table: text) }
        }
        .confirmationDialog("Add \(imported?.count ?? 0) entries?", isPresented: Binding(get: { imported != nil }, set: { if !$0 { imported = nil } })) {
            Button("Add") { model.language.add(imported ?? []) }.disabled(imported?.isEmpty ?? true)
        } message: {
            Text((imported ?? []).prefix(5).map { ($0.wrong.map { wrong in "\(wrong) → " } ?? "") + $0.word }.joined(separator: "\n"))
        }
    }
}

/// Reads a small text file the user picked.
@MainActor private func readTable(_ result: Result<URL, any Error>, problem: (String) -> Void) -> String? {
    do {
        let file = try result.get(), isScoped = file.startAccessingSecurityScopedResource()
        defer { if isScoped { file.stopAccessingSecurityScopedResource() } }
        var encoding = String.Encoding.utf8
        return try String(contentsOf: file, usedEncoding: &encoding)
    } catch {
        problem(error.localizedDescription)
        return nil
    }
}

private struct WordEditor: View {
    let old: WordEntry?
    let known: Set<WordEntry>
    let save: (WordEntry) -> Void
    @State private var word = ""
    @State private var wrong = ""
    @State private var corrects = false
    @Environment(\.dismiss) private var dismiss

    private var entry: WordEntry? { WordEntry(wrong: corrects ? wrong : nil, word: word).cleaned }
    private var isKnown: Bool { entry.map { $0 != old && known.contains($0) } ?? false }

    var body: some View {
        EditorSheet(title: old == nil ? "Add a Word" : "Change the Entry", canSave: entry != nil && !isKnown && (!corrects || entry?.wrong != nil)) {
            if let entry { save(entry) }
        } content: {
            Toggle("Correct a certain mistake", isOn: $corrects)
            if corrects { LabeledField("Murmel writes", text: $wrong, prompt: "Sorvia") }
            LabeledField(corrects ? "It should be" : "Word or name", text: $word, prompt: "Zorvia")
            Text(isKnown ? "This is already in the dictionary." : corrects ? "Replaced in every text, whole words only." : "Murmel looks for words that sound like it.")
                .font(.system(size: 12)).foregroundStyle(isKnown ? AnyShapeStyle(Theme.orange) : AnyShapeStyle(.secondary))
        }
        .onAppear {
            word = old?.word ?? ""
            wrong = old?.wrong ?? ""
            corrects = old?.wrong != nil
        }
    }
}

// MARK: Snippets

/// A few words that stand for a longer text.
struct SnippetsPage: View {
    let model: AppModel
    @State private var search = ""
    @State private var edited: Snippet?
    @State private var picksFile = false
    @State private var imported: [Snippet]?

    var body: some View {
        let shown = model.language.snippets.reversed().filter { search.isEmpty || $0.trigger.localizedStandardContains(search) || $0.text.localizedStandardContains(search) }
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: "Snippets") {
                    SearchField(text: $search).frame(width: 180)
                    Button("Import…", systemImage: "square.and.arrow.down") { picksFile = true }.buttonStyle(.soft).help("A table with two columns: what you say, what is written")
                    Button("Add Snippet") { edited = Snippet(trigger: "", text: "") }.buttonStyle(.ink)
                }
                Banner(id: "snippets", headline: "Say a few words, get the *whole* text", text: "Say “my address” and Murmel writes it out. Good for addresses, links, answers you give often and prompts.") {
                    Button("Add “my email”") { edited = Snippet(trigger: "my email", text: "") }.buttonStyle(BannerButtonStyle())
                }
                if shown.isEmpty {
                    EmptyNote(title: search.isEmpty ? "No snippets yet" : "Nothing found", symbol: "scissors", text: search.isEmpty ? "A snippet works inside a sentence and alone." : "No snippet contains “\(search)”.")
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(shown) { snippet in
                            if snippet.id != shown.first?.id { Theme.line.frame(height: 1).padding(.leading, 16) }
                            ListRow {
                                HStack(alignment: .firstTextBaseline, spacing: 14) {
                                    Text(snippet.trigger).fontWeight(.medium).frame(width: 190, alignment: .leading).lineLimit(1)
                                    Text(Passage(markup: snippet.text).plain.replacing("\n", with: " ")).foregroundStyle(.secondary).lineLimit(1)
                                }
                            } edit: { edited = snippet } remove: { model.language.remove([snippet]) }
                        }
                    }
                    .card()
                }
            }
            .pageWidth()
        }
        .sheet(item: $edited) { snippet in
            SnippetEditor(snippet: snippet, others: model.language.snippets.filter { $0.id != snippet.id }) { model.language.save($0) }
        }
        .fileImporter(isPresented: $picksFile, allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .plainText]) { result in
            if let text = readTable(result, problem: { model.language.problem = $0 }) { imported = Snippet.parse(table: text) }
        }
        .confirmationDialog("Add \(imported?.count ?? 0) snippets?", isPresented: Binding(get: { imported != nil }, set: { if !$0 { imported = nil } })) {
            Button("Add") { model.language.add(imported ?? []) }.disabled(imported?.isEmpty ?? true)
        } message: {
            Text((imported ?? []).prefix(5).map(\.trigger).joined(separator: "\n"))
        }
    }
}

private struct SnippetEditor: View {
    @State var snippet: Snippet
    let others: [Snippet]
    let save: (Snippet) -> Void

    private var isTaken: Bool { others.contains { $0.trigger.lowercased() == snippet.trigger.trimmingCharacters(in: .whitespaces).lowercased() } }

    var body: some View {
        let canSave = snippet.trigger.contains(where: \.isLetter) && !snippet.text.isEmpty && !isTaken
        EditorSheet(title: "Snippet", canSave: canSave) {
            snippet.trigger = snippet.trigger.trimmingCharacters(in: .whitespaces)
            save(snippet)
        } content: {
            LabeledField("When you say", text: $snippet.trigger, prompt: "my address")
            VStack(alignment: .leading, spacing: 5) {
                Text("Murmel writes").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                TextEditor(text: $snippet.text).font(Theme.body).scrollContentBackground(.hidden).padding(6).frame(height: 130)
                    .background(Theme.page, in: .rect(cornerRadius: 9)).overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.line) }
            }
            Text(isTaken ? "Another snippet has these words already." : "**bold**, *italic* and links: \\*\\*bold\\*\\*, \\*italic\\*, \\[text\\](address)")
                .font(.system(size: 12)).foregroundStyle(isTaken ? AnyShapeStyle(Theme.orange) : AnyShapeStyle(.secondary))
        }
    }
}

// MARK: Style

/// How Murmel writes in which kind of app.
struct StylePage: View {
    let model: AppModel
    @State private var group: AppGroup? = .personal

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: "Style")
                Banner(id: "style", headline: "The right tone, *everywhere*", text: "A message to a friend is not a mail to a customer. Choose how Murmel writes in each kind of app, and add your own rules.")
                VStack(alignment: .leading, spacing: 20) {
                    Tabs(selection: $group, items: [(.personal, "Personal"), (.work, "Work"), (.email, "Email"), (.other, "Other"), (nil, "Cleanup")])
                    if let group { GroupStyle(model: model, group: group).id(group) } else { CleanupStyle(model: model) }
                }
            }
            .pageWidth()
        }
    }
}

private struct GroupStyle: View {
    let model: AppModel
    let group: AppGroup
    @State private var rules = ""

    private var sample: String {
        switch group {
        case .personal: "Hey, are we still on for dinner tonight? I can bring dessert. Let me know."
        case .work: "Thanks for the draft. I left two comments. Can we go through it at 3?"
        case .email: "Hi Anna,\n\nthe contract looks good. I will sign it tomorrow.\n\nBest regards"
        default: "The first version is done. Next we look at the numbers."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 178), spacing: 12, alignment: .top)], spacing: 12) {
                // Without capitals, a mail or a report only looks like a mistake.
                ForEach(Tone.allCases.filter { $0 != .veryCasual || group == .personal }, id: \.self) { tone in
                    let isChosen = (model.language.style.tones[group] ?? .formal) == tone
                    Button { model.language.change { $0.tones[group] = tone } } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(tone.name).font(.system(size: 15, weight: .semibold))
                                    Text(tone.detail).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                                }
                                Spacer()
                                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle").foregroundStyle(isChosen ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.quaternary))
                            }
                            Text(tone.apply(to: sample)).font(.system(size: 12.5)).lineSpacing(3).multilineTextAlignment(.leading)
                                .padding(11).frame(maxWidth: .infinity, minHeight: 116, alignment: .topLeading)
                                .background(Theme.soft, in: .rect(cornerRadius: 11))
                        }
                        .padding(14)
                        .background(Theme.card, in: .rect(cornerRadius: 14))
                        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(isChosen ? Theme.accent : Theme.line, lineWidth: isChosen ? 1.5 : 1) }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(isChosen ? .isSelected : [])
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Your rules").font(.system(size: 14, weight: .semibold))
                TextField("For example: Always say du. Never use exclamation marks. End mails with “Best, \(MeetingController.owner)”.", text: $rules, axis: .vertical)
                    .textFieldStyle(.plain).font(Theme.body).lineLimit(2...6).padding(11)
                    .background(Theme.card, in: .rect(cornerRadius: 10)).overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line) }
                Text("In German or English. With rules, a dictation takes one or two seconds longer, because the large model reads it.").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            AppsOfGroup(model: model, group: group)
        }
        .onAppear { rules = model.language.style.rules[group] ?? "" }
        .task(id: rules) {
            // A moment after the last key press.
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { save() }
        }
        .onDisappear(perform: save)
        .onReceive(NotificationCenter.default.publisher(for: .saveNow)) { _ in save() }
    }

    private func save() { model.language.change { $0.rules[group] = rules.isEmpty ? nil : rules } }
}

private struct AppsOfGroup: View {
    let model: AppModel
    let group: AppGroup
    @State private var picksApp = false

    /// Installed ones Murmel knows, and the ones the user added.
    private var apps: [(bundle: String, name: String, icon: NSImage)] {
        let own = model.language.style.apps
        let bundles = group.apps.filter { own[$0] == nil || own[$0] == group } + own.filter { $0.value == group && !group.apps.contains($0.key) }.map(\.key).sorted()
        return bundles.compactMap { bundle in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle).map {
                (bundle, FileManager.default.displayName(atPath: $0.path).replacing(".app", with: ""), NSWorkspace.shared.icon(forFile: $0.path))
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(group == .other ? "Used in every app that is in no other group" : "Used in these apps").font(.system(size: 14, weight: .semibold))
            FlowLayout(spacing: 8) {
                ForEach(apps, id: \.bundle) { app in
                    HStack(spacing: 6) {
                        Image(nsImage: app.icon).resizable().frame(width: 18, height: 18)
                        Text(app.name).font(.system(size: 12.5))
                        if model.language.style.apps[app.bundle] != nil {
                            Button("Remove", systemImage: "xmark") { model.language.change { $0.apps[app.bundle] = nil } }
                                .labelStyle(.iconOnly).buttonStyle(.plain).font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 9).frame(height: 30).card(9)
                }
                Button("Add App…", systemImage: "plus") { picksApp = true }.buttonStyle(.soft)
            }
        }
        .fileImporter(isPresented: $picksApp, allowedContentTypes: [.application]) { result in
            guard case .success(let url) = result, let bundle = Bundle(url: url)?.bundleIdentifier else { return }
            model.language.change { $0.apps[bundle] = group }
        }
        .fileDialogDefaultDirectory(URL(filePath: "/Applications"))
    }
}

private struct CleanupStyle: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            option(.none, "None", "Exactly what was heard, with fillers and mistakes.")
            option(.light, "Light", "Takes out fillers, repetitions and corrections in the middle of a sentence. Sets the punctuation.")
            option(.medium, "Medium", "Also makes long sentences shorter and clearer. Takes one or two seconds longer.")
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Spoken signs and lists").font(.system(size: 14, weight: .semibold))
                    Text("“Neue Zeile”, “new paragraph”, “Komma”, “erstens … zweitens …”, and, after a short pause, “press enter” to send a message.")
                        .font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
                Spacer()
                Switch(isOn: Binding(get: { model.language.style.formats }, set: { isOn in model.language.change { $0.formats = isOn } }), label: "Spoken signs and lists")
            }
            .padding(16).card()
        }
    }

    private func option(_ level: StyleSettings.Cleanup, _ name: String, _ detail: String) -> some View {
        let isChosen = model.language.style.cleanup == level
        return Button { model.language.change { $0.cleanup = level } } label: {
            HStack(spacing: 14) {
                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle").font(.system(size: 16)).foregroundStyle(isChosen ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.quaternary))
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.system(size: 14, weight: .semibold))
                    Text(detail).font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(16)
            .background(Theme.card, in: .rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(isChosen ? Theme.accent : Theme.line, lineWidth: isChosen ? 1.5 : 1) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

extension Tone {
    var name: String {
        switch self {
        case .formal: "Formal"
        case .casual: "Casual"
        case .veryCasual: "very casual"
        case .excited: "Excited!"
        }
    }
    var detail: String {
        switch self {
        case .formal: "Capitals and full punctuation"
        case .casual: "No full stop at the end"
        case .veryCasual: "no capitals, less punctuation"
        case .excited: "More exclamation marks"
        }
    }
}

// MARK: Parts of these pages

/// A row with two actions that appear under the pointer.
private struct ListRow<Content: View>: View {
    @ViewBuilder let content: Content
    let edit: () -> Void
    let remove: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack {
            content.font(Theme.body)
            Spacer()
            HStack(spacing: 0) {
                Button("Change", systemImage: "pencil", action: edit)
                Button("Remove", systemImage: "trash", action: remove)
            }
            .labelStyle(.iconOnly).buttonStyle(.quiet).opacity(isHovered ? 1 : 0)
        }
        .padding(.leading, 16).padding(.trailing, 10).frame(minHeight: 42)
        .background(Theme.ink.opacity(isHovered ? 0.03 : 0))
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .onTapGesture(perform: edit)
        .contextMenu {
            Button("Change…", systemImage: "pencil", action: edit)
            Button("Remove", systemImage: "trash", role: .destructive, action: remove)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Change", edit)
        .accessibilityAction(named: "Remove", remove)
    }
}

/// A small form over the window.
struct EditorSheet<Content: View>: View {
    let title: String
    let canSave: Bool
    let save: () -> Void
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.system(size: 17, weight: .semibold))
            content
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.soft).keyboardShortcut(.cancelAction)
                Button("Save") {
                    save()
                    dismiss()
                }
                .buttonStyle(.ink).keyboardShortcut(.defaultAction).disabled(!canSave)
            }
            .padding(.top, 4)
        }
        .padding(22).frame(width: 440)
        .background(Theme.page).foregroundStyle(Theme.ink).tint(Theme.accent)
    }
}

struct LabeledField: View {
    let label: String
    @Binding var text: String
    let prompt: String

    init(_ label: String, text: Binding<String>, prompt: String) {
        self.label = label
        _text = text
        self.prompt = prompt
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            TextField(prompt, text: $text).textFieldStyle(.plain).font(Theme.body).padding(.horizontal, 10).frame(height: 34)
                .background(Theme.page, in: .rect(cornerRadius: 9)).overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.line) }
                .accessibilityLabel(label)
        }
    }
}

/// Puts one view beside the other and goes on in the next line.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let places = places(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? places.width, height: places.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, point) in zip(subviews, places(subviews, width: bounds.width).points) {
            subview.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }

    private func places(_ subviews: Subviews, width: CGFloat) -> (points: [CGPoint], width: CGFloat, height: CGFloat) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += line + spacing
                line = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            widest = max(widest, x - spacing)
            line = max(line, size.height)
        }
        return (points, widest, y + line)
    }
}
