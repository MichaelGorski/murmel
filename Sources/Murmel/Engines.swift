import MurmelCore

/// Loads each model once, on first use, and keeps it ready for the next dictation.
actor Engines {
    private var speechTask: Task<SpeechEngine, any Error>?
    private var cleanupTask: Task<TextEngine, any Error>?

    func speech() async throws -> SpeechEngine {
        let task = speechTask ?? Task { try await SpeechEngine(.nano) }
        speechTask = task
        do { return try await task.value } catch {
            speechTask = nil
            throw error
        }
    }

    func cleanup() async throws -> TextEngine {
        let task = cleanupTask ?? Task { try TextEngine() }
        cleanupTask = task
        do { return try await task.value } catch {
            cleanupTask = nil
            throw error
        }
    }

    /// Runs both once, because the first use after a start is slow.
    func warmUp() async throws {
        _ = try await speech().transcribe([Float](repeating: 0, count: SpeechEngine.sampleRate))
        _ = await Cleanup.run("Test.", on: try await cleanup())
    }
}
