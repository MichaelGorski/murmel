import Foundation

/// Word error counting for the benchmarks. Case and punctuation do not count.
public enum WordErrors {
    public static func words(_ text: String) -> [String] {
        text.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    /// The fewest insertions, deletions and substitutions that turn `heard` into `reference`.
    public static func count(reference: String, heard: String) -> Int { distance(words(reference), words(heard)) }

    static func distance<Item: Equatable>(_ a: [Item], _ b: [Item]) -> Int {
        var row = Array(0...b.count)
        for i in a.indices {
            var diagonal = row[0]
            row[0] = i + 1
            for j in b.indices {
                let substitution = diagonal + (a[i] == b[j] ? 0 : 1)
                diagonal = row[j + 1]
                row[j + 1] = min(substitution, row[j] + 1, diagonal + 1)
            }
        }
        return row[b.count]
    }
}
