import Foundation
import Testing
@testable import MurmelCore

private func write(_ content: String, to file: URL) throws {
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(content.utf8).write(to: file)
}

@Test func aModelIsKnownByItsContent() throws {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    for (name, start) in [("whisper.bin", "lmgg...."), ("chat.gguf", "GGUF...."), ("notes.gguf", "Milk and bread"), ("empty.bin", "")] {
        try write(start, to: folder.appending(path: name))
    }
    let models = CustomModels(folder: folder).all
    #expect(models.map(\.name) == ["chat", "whisper"] && models.map(\.kind) == [.text, .speech] && models[0].size == 8)
    #expect(CustomModels(folder: folder.appending(path: "none")).all.isEmpty)
}

@Test(arguments: ["lmgg and no model", "GGUF and no model", "just a text"])
func aFileThatDoesNotWorkIsNotKept(content: String) async throws {
    let folder = temporaryFolder(), source = temporaryFolder().appending(path: "my model.bin")
    defer { for item in [folder, source.deletingLastPathComponent()] { try? FileManager.default.removeItem(at: item) } }
    try write(content, to: source)
    let store = CustomModels(folder: folder)
    await #expect { try await store.add(source) } throws: { $0 is CustomModels.Failure && $0.localizedDescription.contains("my model") }
    #expect(((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).isEmpty)
    #expect(FileManager.default.fileExists(atPath: source.path))
}

@Test func aCopyThatWasCutOffIsNoModel() throws {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    try write("lmgg half", to: folder.appending(path: ".adding"))
    #expect(CustomModels(folder: folder).all.isEmpty)
}

@Test func aModelIsNeverReplaced() async throws {
    let folder = temporaryFolder(), other = temporaryFolder()
    defer { for item in [folder, other] { try? FileManager.default.removeItem(at: item) } }
    try write("lmgg first", to: folder.appending(path: "a.bin"))
    try write("lmgg second", to: other.appending(path: "a.bin"))
    let store = CustomModels(folder: folder)
    await #expect(throws: CustomModels.Failure.self) { try await store.add(other.appending(path: "a.bin")) }
    #expect(try Data(contentsOf: folder.appending(path: "a.bin")) == Data("lmgg first".utf8))
    try store.remove(store.all[0])
    #expect(store.all.isEmpty)
}

/// `MURMEL_MODELS=<folder> swift test` tries every Whisper and GGUF model in that folder.
@Test(.enabled(if: ProcessInfo.processInfo.environment["MURMEL_MODELS"] != nil)) func realModelsCanBeAdded() async throws {
    let source = CustomModels(folder: URL(filePath: ProcessInfo.processInfo.environment["MURMEL_MODELS"]!)), folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = CustomModels(folder: folder)
    #expect(!source.all.isEmpty)
    for model in source.all { #expect(try await store.add(model.file).kind == model.kind) }
    #expect(store.all.map(\.id) == source.all.map(\.id))
}

@Test func theChoiceOfASpeechModelIsKept() {
    for model in SpeechEngine.Model.builtIn + [.custom("ggml-large v3.bin")] { #expect(SpeechEngine.Model(rawValue: model.rawValue) == model) }
    #expect(SpeechEngine.Model(rawValue: "") == nil && SpeechEngine.Model(rawValue: "other") == nil)
    #expect(SpeechEngine.Model.custom("ggml-base.bin").name == "ggml-base")
}

@Test func piecesOfAWordAreJoined() {
    let letter = Array("ü".utf8)
    let words = WhisperRecogniser.joined([
        (Array(" Gr".utf8) + letter[..<1], 0, 0.2), (Array(letter[1...]) + Array("n".utf8), 0.2, 0.4), (Array(",".utf8), 0.4, 0.5), ([], 0.5, 0.5),
        (Array(" oder".utf8), 0.6, 0.9), (Array(" ".utf8), 1, 1),
    ])
    #expect(words == [Word("Grün,", 0, 0.5), Word("oder", 0.6, 0.9)])
}

// MARK: Chat formats

@Test func everyModelGetsItsOwnFormat() {
    let qwen = TextEngine.frame("<|im_start|> … <think>"), plain = TextEngine.frame("<|im_start|>")
    #expect(qwen.start == "<|im_start|>system\n" && qwen.middle == "<|im_end|>\n<|im_start|>user\n")
    #expect(qwen.end == "<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n" && plain.end == "<|im_end|>\n<|im_start|>assistant\n")
    #expect(TextEngine.frame("") == plain && TextEngine.frame("a format that nobody knows") == plain)
    #expect(TextEngine.frame("<|turn>").start == "<|turn>system\n")
    let llama = TextEngine.frame("<|start_header_id|> <|end_header_id|>")
    #expect(llama.start.hasPrefix("<|start_header_id|>system") && llama.middle.hasPrefix("<|eot_id|><|start_header_id|>user"))
    #expect(llama.end.hasPrefix("<|eot_id|>") && llama.end.contains("assistant") && !(llama.start + llama.middle + llama.end).contains("⁂"))
}

@Test func thoughtsAreNotPartOfTheAnswer() {
    #expect(TextEngine.withoutThoughts("Hm, let me see.\n</think>\n\nYes.") == "Yes.")
    #expect(TextEngine.withoutThoughts(" Yes. ") == " Yes. ")
}

@Test func onlyTheTrainedModelGetsTheTrainedWords() {
    #expect(Cleanup.instructions(words: ["Murmel"], isTrained: true).hasPrefix("Clean up this dictated transcript."))
    #expect(Cleanup.instructions(words: ["Murmel"], isTrained: false).contains("Examples:"))
    #expect(Cleanup.instructions(words: ["Murmel"], isTrained: false).hasSuffix("Murmel"))
}
