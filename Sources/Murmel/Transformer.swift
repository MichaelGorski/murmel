import AppKit
import MurmelCore

/// Runs a transform on the selected text of any app.
@MainActor @Observable final class Transformer {
    struct Change: Equatable {
        var before: String
        var after: String
        var transform: Transform
    }

    struct Tools {
        var selection: @MainActor () async -> String?
        var run: @Sendable (_ instructions: String, _ text: String) async throws -> String
        var front: @MainActor () -> DictationController.Target?
        var insert: @MainActor (Passage) async -> Bool
        var copy: @MainActor (Passage) -> Void
        var undo: @MainActor () -> Void
    }

    /// The last one, for the comparison.
    private(set) var change: Change?
    private(set) var isWorking = false
    @ObservationIgnored let bar: BarModel
    @ObservationIgnored private let tools: Tools
    /// Shows the comparison.
    @ObservationIgnored var onShowChanges: () -> Void = {}
    @ObservationIgnored private var task: Task<Void, Never>?

    init(bar: BarModel, tools: Tools) {
        self.bar = bar
        self.tools = tools
    }

    func run(_ transform: Transform) {
        guard !isWorking else { return }
        isWorking = true
        task = Task {
            defer { isWorking = false }
            let target = tools.front()
            guard let text = await tools.selection() else { return bar.tell("Select some text first") }
            bar.show(.working(transform.name))
            do {
                let new = try await tools.run(transform.prompt, text)
                try Task.checkCancellation()
                guard new != text else { return bar.tell("Nothing to change") }
                change = Change(before: text, after: new, transform: transform)
                guard tools.front() == target, await tools.insert(Passage(new)) else {
                    tools.copy(Passage(new))
                    return bar.tell("Copied. Press ⌘V", actions: [showChanges])
                }
                bar.tell(transform.name + " done", actions: [showChanges, .init(title: "Undo") { [bar, tools] in
                    // ⌘Z in another app would take back something else.
                    if tools.front() == target { tools.undo() } else { bar.tell("Go back to \(target?.name ?? "the app") and press ⌘Z") }
                }], for: .seconds(6))
            } catch is CancellationError {
                bar.rest()
            } catch { bar.tell(error.localizedDescription) }
        }
    }

    func cancel() { task?.cancel() }

    private var showChanges: BarModel.Action { .init(title: "Changes") { [weak self] in self?.onShowChanges() } }

    /// Writes the last text again. `further` works on the result instead of the original.
    func again(with transform: Transform, further: Bool = false) async -> String? {
        guard var change, !isWorking else { return nil }
        isWorking = true
        defer { isWorking = false }
        do {
            let text = further ? change.after : change.before
            change.before = text
            change.transform = transform
            change.after = try await tools.run(transform.prompt, text)
            self.change = change
            return nil
        } catch { return error.localizedDescription }
    }

    /// For the page that lets the user try a transform.
    func show(_ change: Change) { self.change = change }
}
