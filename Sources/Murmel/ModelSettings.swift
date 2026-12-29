import MurmelCore
import SwiftUI
import UniformTypeIdentifiers

/// Which model does what, and the ones that the user added.
struct ModelSettings: View {
    @Bindable var preferences: Preferences
    var store: CustomModels
    @State private var own: [CustomModel] = []
    @State private var isChoosing = false
    @State private var testing: String?
    @State private var problem: String?
    @State private var leaving: CustomModel?

    var body: some View {
        SettingsGroup(title: "Speech") {
            speechRow("Dictation", "Also for the live captions.", SpeechEngine.Model.builtIn, $preferences.speechModel)
            speechRow("Transcripts of meetings", "Written after the meeting.", SpeechEngine.Model.builtInForMeetings, $preferences.meetingModel)
        }
        SettingsGroup(title: "Text") {
            textRow("Cleanup", "Removes fillers and slips from what you said.", "Text Edit 2B", TextEngine.cleanupModel, $preferences.cleanupModel)
            textRow("Writing", "For summaries, transforms and questions.", "Qwen3.5 9B", TextEngine.summaryModel, $preferences.writingModel)
        }
        SettingsGroup(title: "Your models") {
            ForEach(own) { model in
                SettingRow(title: model.name, detail: "\(model.kind == .speech ? "Speech" : "Text"), \(model.size.formatted(.byteCount(style: .file)))") {
                    Button("Remove \(model.name)", systemImage: "trash") { leaving = model }.labelStyle(.iconOnly).buttonStyle(.soft)
                }
            }
            SettingRow(title: "Add a model", detail: detail) {
                if testing == nil { Button("Choose File…") { isChoosing = true }.buttonStyle(.soft) } else { ProgressView().controlSize(.small) }
            }
        }
        .onAppear { own = store.all }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.data]) { result in
            if case .success(let file) = result { add(file) }
        }
        .confirmationDialog("Remove “\(leaving?.name ?? "")”?", isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }), presenting: leaving) { model in
            Button("Remove", role: .destructive) { remove(model) }
        } message: { _ in Text("Murmel deletes its copy. The file that you added stays where it is.") }
    }

    private var detail: String {
        if let testing { return "Trying out \(testing)…" }
        return problem ?? "A Whisper model in the ggml format (.bin) for speech, or a chat model in the GGUF format for texts. Murmel keeps a copy."
    }

    private func speechRow(_ title: String, _ detail: String, _ models: [SpeechEngine.Model], _ selection: Binding<SpeechEngine.Model>) -> some View {
        SettingRow(title: title, detail: "\(detail) \(Self.quality(selection.wrappedValue))") {
            Picker(title, selection: selection) {
                ForEach(models, id: \.self) { model in
                    let isInstalled = model.isInstalled()
                    Text(isInstalled ? model.name : "\(model.name) (not installed)").tag(model).selectionDisabled(!isInstalled)
                }
                Divider()
                ForEach(own.filter { $0.kind == .speech }) { Text(Self.short($0.name)).tag(SpeechEngine.Model.custom($0.id)) }
            }
            .labelsHidden().fixedSize()
        }
    }

    private func textRow(_ title: String, _ detail: String, _ standard: String, _ file: URL, _ selection: Binding<String>) -> some View {
        let isInstalled = FileManager.default.fileExists(atPath: file.path)
        return SettingRow(title: title, detail: detail) {
            Picker(title, selection: selection) {
                Text(isInstalled ? standard : "\(standard) (not installed)").tag("").selectionDisabled(!isInstalled)
                Divider()
                ForEach(own.filter { $0.kind == .text }) { Text(Self.short($0.name)).tag($0.id) }
            }
            .labelsHidden().fixedSize()
        }
    }

    /// Names of model files can be longer than the row.
    private static func short(_ name: String) -> String { name.count > 30 ? "\(name.prefix(18))…\(name.suffix(10))" : name }

    /// Measured, see docs/benchmarks.md.
    private static func quality(_ model: SpeechEngine.Model) -> String {
        switch model {
        case .tiny: "The fastest and smallest: about 9 of 100 words are wrong."
        case .nano: "Fast and accurate: about 4 of 100 words are wrong."
        case .large: "The most accurate, and the slowest: about 3 of 100 words are wrong."
        case .custom: "A model that you added."
        }
    }

    private func add(_ file: URL) {
        testing = file.lastPathComponent
        problem = nil
        Task {
            let isOpen = file.startAccessingSecurityScopedResource()
            defer { if isOpen { file.stopAccessingSecurityScopedResource() } }
            do { _ = try await store.add(file) } catch { problem = error.localizedDescription }
            own = store.all
            testing = nil
        }
    }

    private func remove(_ model: CustomModel) {
        preferences.forget(model)
        do { try store.remove(model) } catch { problem = error.localizedDescription }
        own = store.all
    }
}
