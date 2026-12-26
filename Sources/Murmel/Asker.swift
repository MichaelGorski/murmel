import Foundation
import MurmelCore

/// Questions to everything, to one project or to one meeting.
@MainActor @Observable final class Asker {
    /// Where the answer is looked for.
    struct Place: Equatable {
        let name: String
        /// Nil for the whole library.
        let entries: Set<EntryID>?
        static let everything = Place(name: "Everything", entries: nil)
    }

    private(set) var exchanges: [Ask.Exchange] = []
    /// The question that is being answered right now.
    private(set) var question: String?
    private(set) var problem: String?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let store: ListStore<Ask.Exchange>
    @ObservationIgnored private let answer: @Sendable (_ question: String, _ excerpts: [Ask.Excerpt], _ earlier: [Ask.Exchange]) async throws -> Ask.Answer
    private static let limit = 200

    init(library: URL = Folders.library, answer: @escaping @Sendable (String, [Ask.Excerpt], [Ask.Exchange]) async throws -> Ask.Answer) {
        store = ListStore("questions.json", folder: library)
        self.answer = answer
        do { exchanges = try store.all() } catch { problem = error.localizedDescription }
    }

    convenience init(library: URL = Folders.library, engines: Engines) {
        self.init(library: library) { question, excerpts, earlier in
            let engine = try await engines.large()
            let query = await Ask.query(for: question, engine: engine)
            return try await Ask.answer(question, from: Ask.rank(excerpts, for: query), earlier: earlier, engine: engine)
        }
    }

    /// The ones of one place, the oldest first.
    func exchanges(in place: Place) -> [Ask.Exchange] { exchanges.filter { $0.place == place.name } }

    func ask(_ question: String, in place: Place, entries: [LibraryEntry]) {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, self.question == nil else { return }
        self.question = question
        problem = nil
        // A follow-up belongs to what was asked a moment ago, not to last week.
        let earlier = exchanges(in: place).filter { Date.now.timeIntervalSince($0.date) < 1_800 }
        let chosen = entries.filter { place.entries?.contains($0.id) ?? true }
        task = Task {
            defer { self.question = nil }
            do {
                let excerpts = await Task.detached { chosen.flatMap(\.excerpts) }.value
                let answer = try await answer(question, excerpts, earlier)
                try Task.checkCancellation()
                // What the file has now, which can be more than at the start: it may have been unreadable then.
                exchanges = try store.all()
                // The file knows whole seconds only, and every exchange needs its own.
                let date = max(.now, (exchanges.last?.date ?? .distantPast) + 1)
                let new = Ask.Exchange(date: date, question: question, place: place.name, answer: answer)
                exchanges = Array((exchanges + [new]).suffix(Self.limit))
                try store.save(exchanges)
            } catch is CancellationError {
            } catch { problem = error.localizedDescription }
        }
    }

    func cancel() { task?.cancel() }

    func remove(_ exchange: Ask.Exchange) {
        do {
            exchanges = try store.all().filter { $0.id != exchange.id }
            try store.save(exchanges)
        } catch { problem = error.localizedDescription }
    }
}
