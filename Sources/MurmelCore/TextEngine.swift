import Accelerate
import Foundation
import llama

/// Runs a local language model on the GPU. Reads its model from disk and never downloads one.
public actor TextEngine {
    public enum Failure: Error, LocalizedError {
        case modelMissing(URL)
        case loadFailed(URL)
        case tooLong
        case decodeFailed(Int32)
        case invalidGrammar
        case noAnswer

        public var errorDescription: String? {
            switch self {
            case .modelMissing(let url): "Text model missing at \(url.path). Run scripts/fetch-models.sh, or choose a model of your own in Settings > Models."
            case .loadFailed(let url): "Text model at \(url.path) could not be loaded."
            case .tooLong: "The text is too long for the text model."
            case .decodeFailed(let code): "The text model stopped with code \(code)."
            case .invalidGrammar: "The output format is invalid."
            case .noAnswer: "The text model gave no answer."
            }
        }
    }

    private static let backend: Void = {
        llama_log_set({ _, _, _ in }, nil)
        llama_backend_init()
    }()

    private let model: OpaquePointer
    private let context: OpaquePointer
    private let batch: OpaquePointer
    private let vocabulary: OpaquePointer
    private let frame: Frame
    /// The model that was trained to clean up dictations, for which every word of the request matters.
    nonisolated let isTextEdit: Bool

    public init(_ url: URL = TextEngine.cleanupModel, contextTokens: Int = 8192) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { throw Failure.modelMissing(url) }
        _ = Self.backend
        guard let model = llama_model_load_from_file(url.path, llama_model_default_params()) else {
            throw Failure.loadFailed(url)
        }
        var parameters = llama_context_default_params()
        parameters.n_ctx = UInt32(contextTokens)
        parameters.n_batch = 2048
        parameters.n_outputs_max = 1
        guard let context = llama_init_from_model(model, parameters) else {
            llama_model_free(model)
            throw Failure.loadFailed(url)
        }
        self.model = model
        self.context = context
        batch = llama_batch_ext_init(context)
        vocabulary = llama_model_get_vocab(model)
        frame = Self.frame(llama_model_chat_template(model, nil).map { String(cString: $0) } ?? "")
        isTextEdit = url.lastPathComponent.localizedCaseInsensitiveContains("text-edit")
    }

    isolated deinit {
        llama_batch_ext_free(batch)
        llama_free(context)
        llama_model_free(model)
    }

    /// Answers one request, without a thinking phase. The same input always gives the same output.
    /// `grammar` (GBNF, start symbol "root") limits what the model can write, for example to a certain JSON.
    public func complete(system: String, user: String, maxTokens: Int, grammar: String? = nil) throws -> String {
        // Both texts are tokenized as plain text, so nothing that was said can act as a control token.
        let prompt = tokens(frame.start, control: true, isStart: true) + tokens(system, control: false) + tokens(frame.middle, control: true)
            + tokens(user, control: false) + tokens(frame.end, control: true)
        guard prompt.count + maxTokens <= Int(llama_n_ctx(context)) else { throw Failure.tooLong }

        var limits: UnsafeMutablePointer<llama_sampler>?
        if let grammar {
            limits = llama_sampler_init_grammar(vocabulary, grammar, "root")
            guard limits != nil else { throw Failure.invalidGrammar }
        }
        defer { if let limits { llama_sampler_free(limits) } }

        llama_memory_clear(llama_get_memory(context), true)
        let batchSize = Int(llama_n_batch(context))
        for start in stride(from: 0, to: prompt.count, by: batchSize) {
            try Task.checkCancellation()
            try decode(Array(prompt[start..<min(start + batchSize, prompt.count)]), at: start)
        }
        var output: [UInt8] = []
        for step in 0..<maxTokens {
            try Task.checkCancellation()
            let token = try bestToken(limits)
            if llama_vocab_is_eog(vocabulary, token) { return Self.withoutThoughts(String(decoding: output, as: UTF8.self)) }
            output += bytes(token)
            try decode([token], at: prompt.count + step)
        }
        throw Failure.tooLong
    }

    /// What stands before the instructions, between them and the text of the user, and after that.
    typealias Frame = (start: String, middle: String, end: String)

    /// In the format that the model was trained on. A thinking phase is closed at once.
    static func frame(_ template: String) -> Frame {
        // Gemma 4, which llama.cpp does not know by its template.
        if template.contains("<|turn>") {
            return ("<|turn>system\n", "<turn|>\n<|turn>user\n", "<turn|>\n<|turn>model\n<|channel>thought\n<channel|>")
        }
        var frame: Frame = ("<|im_start|>system\n", "<|im_end|>\n<|im_start|>user\n", "<|im_end|>\n<|im_start|>assistant\n")
        if !template.isEmpty, !template.contains("<|im_start|>"), let known = knownFrame(template) { frame = known }
        if template.contains("<think>") { frame.end += (frame.end.contains("<think>") ? "" : "<think>\n\n") + "</think>\n\n" }
        return frame
    }

    /// The formats that llama.cpp knows, such as those of Llama, Mistral, Gemma 3 and Phi.
    private static func knownFrame(_ template: String) -> Frame? {
        let system = "⁂1⁂", user = "⁂2⁂"
        let parts = ["system", system, "user", user].map { strdup($0) }
        defer { parts.forEach { free($0) } }
        let messages = [llama_chat_message(role: parts[0], content: parts[1]), llama_chat_message(role: parts[2], content: parts[3])]
        var text = [CChar](repeating: 0, count: 4_096)
        let length = llama_chat_apply_template(template, messages, messages.count, true, &text, Int32(text.count))
        guard length > 0, length < text.count else { return nil }
        let whole = String(decoding: text.prefix(Int(length)).map(UInt8.init(bitPattern:)), as: UTF8.self)
        guard let first = whole.range(of: system), let second = whole.range(of: user), first.upperBound <= second.lowerBound else { return nil }
        return (String(whole[..<first.lowerBound]), String(whole[first.upperBound..<second.lowerBound]), String(whole[second.upperBound...]))
    }

    /// Some models think aloud, although the phase was closed.
    static func withoutThoughts(_ answer: String) -> String {
        guard let end = answer.range(of: "</think>", options: .backwards) else { return answer }
        return answer[end.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The most likely next token that `limits` allows.
    private func bestToken(_ limits: UnsafeMutablePointer<llama_sampler>?) throws -> llama_token {
        guard let logits = llama_get_logits_ith(context, -1) else { throw Failure.decodeFailed(-1) }
        let count = vDSP_Length(llama_vocab_n_tokens(vocabulary))
        var highest: Float = 0
        var index: vDSP_Length = 0
        vDSP_maxvi(logits, 1, &highest, &index, count)
        var best = llama_token(index)
        guard let limits else { return best }

        // Checking one token is quick, checking all of them is slow and rarely needed.
        func check(_ candidates: inout [llama_token_data]) {
            candidates.withUnsafeMutableBufferPointer {
                var list = llama_token_data_array(data: $0.baseAddress, size: $0.count, selected: -1, sorted: false)
                llama_sampler_apply(limits, &list)
            }
        }
        var single = [llama_token_data(id: best, logit: highest, p: 0)]
        check(&single)
        if single[0].logit == -.infinity {
            var all = (0..<Int(count)).map { llama_token_data(id: llama_token($0), logit: logits[$0], p: 0) }
            check(&all)
            best = all.max { $0.logit < $1.logit }!.id
        }
        llama_sampler_accept(limits, best)
        return best
    }

    private func decode(_ tokens: [llama_token], at start: Int) throws {
        llama_batch_ext_clear(batch)
        for (offset, token) in tokens.enumerated() {
            let index = llama_batch_ext_add_token(batch, 0, token)
            guard index >= 0 else { throw Failure.decodeFailed(index) }
            var position = llama_pos(start + offset)
            _ = llama_batch_ext_set_pos(batch, index, &position)
            _ = llama_batch_ext_set_output_logits(batch, index, offset == tokens.count - 1)
        }
        let code = llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch)
        guard code == 0 else { throw Failure.decodeFailed(code) }
    }

    private func tokens(_ text: String, control: Bool, isStart: Bool = false) -> [llama_token] {
        let length = Int32(text.utf8.count)
        // A token covers at least one byte, so the byte count and one start token are always enough room.
        return [llama_token](unsafeUninitializedCapacity: Int(length) + 1) { buffer, count in
            count = Int(llama_tokenize(vocabulary, text, length, buffer.baseAddress, length + 1, isStart, control))
        }
    }

    private func bytes(_ token: llama_token) -> [UInt8] {
        var piece = [CChar](repeating: 0, count: 256)
        let count = llama_token_to_piece(vocabulary, token, &piece, Int32(piece.count), 0, false)
        return piece.prefix(max(0, Int(count))).map(UInt8.init(bitPattern:))
    }

    /// Chosen in docs/benchmarks.md.
    public static var summaryModel: URL {
        Folders.models.appending(path: "text/Qwen3.5-9B-Q4_K_M.gguf")
    }

    public static var cleanupModel: URL {
        Folders.models.appending(path: "text/openwhispr-text-edit-2b-v1-Q4_K_M.gguf")
    }
}
