import Testing
@testable import MurmelCore

@Test(arguments: [
    ("Guten Morgen, Jürgen!", "guten morgen jürgen", 0),
    ("we ship on Monday", "we ship Monday", 1),
    ("we ship on Monday", "we shipped on a Monday", 2),
    ("", "extra words", 2),
    ("zwei Wörter", "", 2),
])
func countsWordErrors(reference: String, heard: String, expected: Int) {
    #expect(WordErrors.count(reference: reference, heard: heard) == expected)
}
