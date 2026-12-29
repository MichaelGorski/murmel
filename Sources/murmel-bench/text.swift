import Foundation
import MurmelCore

private struct Case: Decodable {
    let id: String
    let words: [String]?
    let `in`: String
    /// Each entry must appear in the result; `|` separates accepted spellings.
    let must: [String]
    let not: [String]
}

func benchText(_ file: URL, _ model: URL) async throws {
    let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: file))
    let clock = ContinuousClock()
    let loadStart = clock.now
    let engine = try TextEngine(model)
    print("loaded in \(clock.now - loadStart)")
    _ = await Cleanup.run("Test.", on: engine)  // the first run prepares the GPU

    var passed = 0
    var times: [Duration] = []
    for test in cases {
        let start = clock.now
        let text = await Cleanup.run(test.in, words: test.words ?? [], on: engine)
        times.append(clock.now - start)
        let missing = test.must.filter { !$0.split(separator: "|").contains { text.contains($0) } }
        let left = test.not.filter { text.localizedCaseInsensitiveContains($0) }
        let ok = missing.isEmpty && left.isEmpty
        if ok { passed += 1 }
        print("\(ok ? "PASS" : "FAIL") \(test.id) \(times.last!) \(text)")
        if !ok { print("  missing \(missing), left \(left)") }
    }
    print("passed \(passed)/\(cases.count), median \(times.sorted()[times.count / 2]), slowest \(times.max()!)")
}
