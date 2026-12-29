import MurmelCore

/// Loads each model once, on first use. The two for dictation stay ready until another one is chosen; the large one goes after a while without work,
/// because it needs about as much memory as everything else together.
actor Engines {
    private var speechTask: (model: SpeechEngine.Model, task: Task<SpeechEngine, any Error>)?
    private var cleanupTask: Task<TextEngine, any Error>?
    private var largeTask: Task<TextEngine, any Error>?
    private var largeUses = 0
    private static let patience = Duration.seconds(300)

    func speech(_ model: SpeechEngine.Model) async throws -> SpeechEngine {
        let known = speechTask?.model == model ? speechTask?.task : nil
        let task = known ?? Task { try await SpeechEngine(model) }
        speechTask = (model, task)
        do { return try await task.value } catch {
            if speechTask?.model == model { speechTask = nil }
            throw error
        }
    }

    /// For the final transcript of a meeting. The dictation model is used when it is the same, so that no model is in memory twice.
    func speech(forMeeting model: SpeechEngine.Model) async throws -> SpeechEngine {
        speechTask?.model == model ? try await speech(model) : try await SpeechEngine(model)
    }

    func cleanup() async throws -> TextEngine {
        let task = cleanupTask ?? Task { try TextEngine() }
        cleanupTask = task
        do { return try await task.value } catch {
            cleanupTask = nil
            throw error
        }
    }

    /// For transforms and questions. Asking for it early hides the three seconds it takes to load.
    @discardableResult func large() async throws -> TextEngine {
        let task = largeTask ?? Task { try TextEngine(TextEngine.summaryModel, contextTokens: Ask.contextTokens) }
        largeTask = task
        largeUses += 1
        let use = largeUses
        Task {
            try? await Task.sleep(for: Self.patience)
            // Whoever still works with it keeps it until the work is done.
            if use == largeUses { largeTask = nil }
        }
        do { return try await task.value } catch {
            largeTask = nil
            throw error
        }
    }

    /// Runs both once, because the first use after a start is slow.
    func warmUp(_ model: SpeechEngine.Model) async throws {
        _ = try await speech(model).transcribe([Float](repeating: 0, count: SpeechEngine.sampleRate))
        _ = await Cleanup.run("Test.", on: try await cleanup())
    }
}
