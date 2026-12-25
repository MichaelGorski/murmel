import Foundation
import llama

/// Runs a local language model on the GPU. Reads its model from disk and never downloads one.
public actor TextEngine {
    public enum Failure: Error, LocalizedError {
        case modelMissing(URL)
        case loadFailed(URL)
        case tooLong
        case decodeFailed(Int32)

        public var errorDescription: String? {
            switch self {
            case .modelMissing(let url): "Text model missing at \(url.path). Run scripts/fetch-models.sh."
            case .loadFailed(let url): "Text model at \(url.path) could not be loaded."
            case .tooLong: "The text is too long for the text model."
            case .decodeFailed(let code): "The text model stopped with code \(code)."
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
    private let sampler: UnsafeMutablePointer<llama_sampler>
    private let vocabulary: OpaquePointer

    public init(_ url: URL = TextEngine.cleanupModel, contextTokens: Int = 8192) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { throw Failure.modelMissing(url) }
        _ = Self.backend
        guard let model = llama_model_load_from_file(url.path, llama_model_default_params()) else {
            throw Failure.loadFailed(url)
        }
        var parameters = llama_context_default_params()
        parameters.n_ctx = UInt32(contextTokens)
        parameters.n_batch = UInt32(contextTokens)
        parameters.n_outputs_max = 1
        guard let context = llama_init_from_model(model, parameters) else {
            llama_model_free(model)
            throw Failure.loadFailed(url)
        }
        self.model = model
        self.context = context
        batch = llama_batch_ext_init(context)
        sampler = llama_sampler_init_greedy()
        vocabulary = llama_model_get_vocab(model)
    }

    isolated deinit {
        llama_sampler_free(sampler)
        llama_batch_ext_free(batch)
        llama_free(context)
        llama_model_free(model)
    }

    /// Answers one request in the Qwen chat format, without a thinking phase. The same input always gives the same output.
    public func complete(system: String, user: String, maxTokens: Int) throws -> String {
        // `user` is tokenized as plain text, so nothing that was said can act as a control token.
        let prompt =
            tokens("<|im_start|>system\n\(system)<|im_end|>\n<|im_start|>user\n", control: true)
            + tokens(user, control: false)
            + tokens("<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n", control: true)
        guard prompt.count + maxTokens <= Int(llama_n_ctx(context)) else { throw Failure.tooLong }

        llama_memory_clear(llama_get_memory(context), true)
        try decode(prompt, at: 0)
        var output: [UInt8] = []
        for step in 0..<maxTokens {
            try Task.checkCancellation()
            let token = llama_sampler_sample(sampler, context, -1)
            if llama_vocab_is_eog(vocabulary, token) { return String(decoding: output, as: UTF8.self) }
            output += bytes(token)
            try decode([token], at: prompt.count + step)
        }
        throw Failure.tooLong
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

    private func tokens(_ text: String, control: Bool) -> [llama_token] {
        let length = Int32(text.utf8.count)
        // A token covers at least one byte, so the byte count is always enough room.
        return [llama_token](unsafeUninitializedCapacity: Int(length)) { buffer, count in
            count = Int(llama_tokenize(vocabulary, text, length, buffer.baseAddress, length, false, control))
        }
    }

    private func bytes(_ token: llama_token) -> [UInt8] {
        var piece = [CChar](repeating: 0, count: 256)
        let count = llama_token_to_piece(vocabulary, token, &piece, Int32(piece.count), 0, false)
        return piece.prefix(max(0, Int(count))).map(UInt8.init(bitPattern:))
    }

    public static var cleanupModel: URL {
        SpeechEngine.defaultModelsFolder.appending(path: "text/openwhispr-text-edit-2b-v1-Q4_K_M.gguf")
    }
}
