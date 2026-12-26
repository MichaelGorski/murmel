import Foundation
import MurmelCore

private struct Case: Decodable {
    let id: String
    /// Exactly one of these: a built-in transform, a spoken command or a rule of the author.
    let transform, command, rule: String?
    let `in`: String?
    /// Each entry must appear in the result; `|` separates accepted spellings.
    let must, not: [String]
    /// The longest result that is all right, compared with the text before; 0 is any length.
    let most: Double
}

func benchRewrite(_ model: URL, _ file: URL) async throws {
    let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: file))
    let clock = ContinuousClock()
    var start = clock.now
    let engine = try TextEngine(model, contextTokens: Rewriter.contextTokens)
    print("loaded \(model.lastPathComponent) in \(clock.now - start)")
    _ = try await Rewriter.run("Correct it.", on: "Test.", engine: engine)  // the first run prepares the GPU

    var passed = 0, times: [Duration] = []
    for test in cases {
        start = clock.now
        let before = test.in ?? "", text: String
        if let name = test.transform {
            text = try await Rewriter.run(Transform.builtIn.first { $0.name == name }!.prompt, on: before, engine: engine)
        } else if let command = test.command {
            text = try await Rewriter.command(command, selection: test.in, engine: engine)
        } else {
            var style = StyleSettings()
            style.rules[.other] = test.rule
            let composer = Composer(words: [], snippets: [], style: style)
            text = await composer.compose(before, app: nil, clean: { text, _ in text }) { try await Rewriter.run($1, on: $0, engine: engine) }.passage.plain
        }
        times.append(clock.now - start)
        let missing = test.must.filter { !$0.split(separator: "|", omittingEmptySubsequences: false).contains { text.localizedCaseInsensitiveContains($0.isEmpty ? "|" : $0) } }
        let left = test.not.filter { text.contains($0) }
        let isLong = test.most > 0 && Double(text.count) > Double(before.count) * test.most
        let ok = missing.isEmpty && left.isEmpty && !isLong
        if ok { passed += 1 }
        print("\(ok ? "PASS" : "FAIL") \(test.id) \(times.last!)\n\(text)\n")
        if !ok { print("  missing \(missing), left \(left), too long \(isLong)\n") }
    }
    print("passed \(passed)/\(cases.count), median \(times.sorted()[times.count / 2]), slowest \(times.max()!)")
}
