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
            case .modelMissing(let url): "Text model missing at \(url.path). Run scripts/fetch-models.sh."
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
    private let isGemma: Bool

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
        var architecture = [CChar](repeating: 0, count: 64)
        llama_model_meta_val_str(model, "general.architecture", &architecture, architecture.count)
        isGemma = architecture.starts(with: "gemma".utf8CString.dropLast())
    }

    isolated deinit {
        llama_batch_ext_free(batch)
        llama_free(context)
        llama_model_free(model)
    }

    /// Answers one request, without a thinking phase. The same input always gives the same output.
    /// `grammar` (GBNF, start symbol "root") limits what the model can write, for example to a certain JSON.
    public func complete(system: String, user: String, maxTokens: Int, grammar: String? = nil) throws -> String {
        let (open, middle, end) =
            isGemma
            ? ("<|turn>system\n\(system)<turn|>\n<|turn>user\n", user, "<turn|>\n<|turn>model\n<|channel>thought\n<channel|>")
            : ("<|im_start|>system\n\(system)<|im_end|>\n<|im_start|>user\n", user, "<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n")
        // `user` is tokenized as plain text, so nothing that was said can act as a control token.
        let prompt = tokens(open, control: true, isStart: true) + tokens(middle, control: false) + tokens(end, control: true)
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
            if llama_vocab_is_eog(vocabulary, token) { return String(decoding: output, as: UTF8.self) }
            output += bytes(token)
            try decode([token], at: prompt.count + step)
        }
        throw Failure.tooLong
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
