import Foundation
import Testing
@testable import MurmelCore

// MARK: Snippets

private let snippets = [
    Snippet(trigger: "meine Mailadresse", text: "hallo@example.com"),
    Snippet(trigger: "meine", text: "FALSCH"),
    Snippet(trigger: "Grußformel", text: "Mit **besten** Grüßen\n[Web](https://example.com)"),
]

@Test(arguments: [
    ("Meine Mailadresse.", "hallo@example.com"),  // alone, without the full stop
    ("Schreib an meine Mailadresse, bitte.", "Schreib an hallo@example.com, bitte."),
    ("Das sind keinemeine Sachen.", "Das sind keinemeine Sachen."),
    ("Bis dann. Grußformel", "Bis dann. Mit besten Grüßen\nWeb (https://example.com)"),
])
func snippetsAreFilledIn(text: String, expected: String) {
    #expect(Snippet.expand(text, with: snippets).plain == expected)
}

@Test func onlyFormattedSnippetsBringFormatting() {
    #expect(Snippet.expand("Meine Mailadresse", with: snippets).html == nil)
    let html = Snippet.expand("A < B. Grußformel", with: snippets).html
    #expect(html == "<meta charset=\"utf-8\">A &lt; B. Mit <b>besten</b> Grüßen<br><a href=\"https://example.com\">Web</a>")
    // Signs that mean nothing stay.
    #expect(Passage(markup: "2 * 3 * 4 ** und [so]").html == nil)
    #expect(Passage(markup: "2 * 3 * 4 ** und [so]").plain == "2 * 3 * 4 ** und [so]")
    #expect(Passage(markup: "*schräg* und **fett**").plain == "schräg und fett")
}

@Test func aCalculationIsNotFormatting() {
    #expect(Passage(markup: "5*3*2 = 30") == Passage("5*3*2 = 30"))
    #expect(Passage(markup: "2**3**4 und a*b*c") == Passage("2**3**4 und a*b*c"))
    #expect(Passage(markup: "(*wichtig*), 5*3 und **fett**.") == Passage("(wichtig), 5*3 und fett.", html: "(<i>wichtig</i>), 5*3 und <b>fett</b>."))
}

@Test func snippetsAreStored() throws {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = SnippetStore(folder: folder)
    #expect(try store.all().isEmpty)
    try store.save(snippets)
    #expect(try store.all() == snippets)
    try Data("kaputt".utf8).write(to: folder.appending(path: "snippets.json"))
    #expect(throws: (any Error).self) { try store.all() }
}

// MARK: Tones

@Test(arguments: [
    (Tone.formal, "Hallo Anna, wie geht es dir? Ich komme um 9.", "Hallo Anna, wie geht es dir? Ich komme um 9."),
    (.casual, "Hallo Anna, wie geht es dir? Ich komme um 9.", "Hallo Anna, wie geht es dir? Ich komme um 9"),
    (.casual, "Warte mal...", "Warte mal..."),
    (.casual, "Kommst du?", "Kommst du?"),
    (.veryCasual, "Hallo Anna, ich schicke dir die PDF von GitHub.", "hallo anna, ich schicke dir die PDF von GitHub"),
    (.excited, "Danke. Das hat super geklappt. Bis morgen.", "Danke! Das hat super geklappt. Bis morgen!"),
    (.excited, "Kommst du?", "Kommst du?"),
    (.excited, "Hallo Dr. Meier.", "Hallo Dr. Meier!"),
    (.excited, "Das kostet z. B. 5 Euro.", "Das kostet z. B. 5 Euro!"),
    (.excited, "Bis 3. Mai.", "Bis 3. Mai!"),
    (.excited, "Ja. Das geht.", "Ja! Das geht!"),
])
func tonesChangeOnlyTheSigns(tone: Tone, text: String, expected: String) {
    #expect(tone.apply(to: text) == expected)
}

@Test func aLongCasualTextKeepsItsLastStop() {
    let text = String(repeating: "Das ist ein Satz. ", count: 11).trimmingCharacters(in: .whitespaces)
    #expect(Tone.casual.apply(to: text) == text)
}

@Test func appsBelongToGroups() {
    #expect(AppGroup.of("com.apple.MobileSMS") == .personal)
    #expect(AppGroup.of("com.tinyspeck.slackmacgap") == .work)
    #expect(AppGroup.of("com.apple.mail") == .email)
    #expect(AppGroup.of("com.apple.Terminal") == .code)
    #expect(AppGroup.of("com.apple.Notes") == .other)
    #expect(AppGroup.of(nil) == .other)
}

// MARK: Spoken signs, lines and lists

@Test(arguments: [
    ("Hallo Anna neue Zeile wie geht es dir", ["Hallo Anna", "wie geht es dir"], ["\n"]),
    ("Erster Teil. Neuer Absatz. Zweiter Teil.", ["Erster Teil.", "Zweiter Teil."], ["\n\n"]),
    ("One, new line, two, new paragraph, three", ["One", "two", "three"], ["\n", "\n\n"]),
    ("Füge eine neue Zeile ein", ["Füge eine neue Zeile ein"], []),  // about a line, not a command
    ("Add a new line here", ["Add a new line here"], []),
    ("neue Zeile", ["neue Zeile"], []),
    ("We launched our new line of products", ["We launched our new line of products"], []),
    ("Add a brand new line here", ["Add a brand new line here"], []),
    ("Das ist unsere neue Zeile hier", ["Das ist unsere neue Zeile hier"], []),
    ("Da steht eine ganz neue Zeile drin", ["Da steht eine ganz neue Zeile drin"], []),
    ("So machen wir das neue Zeile Bis morgen", ["So machen wir das", "Bis morgen"], ["\n"]),
    ("Die Liste ist jetzt komplett neue Zeile Viele Grüße", ["Die Liste ist jetzt komplett", "Viele Grüße"], ["\n"]),
])
func linesAreSpoken(raw: String, parts: [String], breaks: [String]) {
    let spoken = Spoken(raw)
    #expect(spoken.parts == parts)
    #expect(spoken.breaks == breaks)
}

@Test func enterIsPressedOnlyAtTheEnd() {
    #expect(Spoken("Bin gleich da. Press enter.").pressesReturn)
    #expect(Spoken("Bin gleich da. Press enter.").parts == ["Bin gleich da."])
    #expect(Spoken("Bin gleich da, Enter drücken").parts == ["Bin gleich da"])
    #expect(!Spoken("Press enter to continue").pressesReturn)
    #expect(!Spoken("Du musst Enter drücken").pressesReturn)
    #expect(!Spoken("press enter").pressesReturn)
}

/// A message that was sent cannot be taken back.
@Test(arguments: [
    "Du musst nur noch Enter drücken.", "Wir müssen danach nur Enter drücken.", "Nach der Eingabe Enter drücken.", "Type your name and just press enter.",
    "Wenn du fertig bist, drück Enter.", "Gib den Namen ein und, sobald du fertig bist, drück Enter.", "To continue, press enter.", "Um zu speichern, drücke Enter",
    "Du musst nur noch speichern, Enter drücken.", "You just save it, press enter.",
])
func talkingAboutTheKeyDoesNotPressIt(raw: String) {
    #expect(!Spoken(raw).pressesReturn && Spoken(raw).parts == [raw])
}

@Test(arguments: [
    ("hello comma Sam", "hello, Sam"),
    ("Hallo Komma Anna Ausrufezeichen", "Hallo, Anna!"),
    ("Hallo, Komma, Anna.", "Hallo, Anna."),
    ("Kommst du Fragezeichen Ich bin da Punkt", "Kommst du? Ich bin da."),
    ("Das ist ein wichtiger Punkt.", "Das ist ein wichtiger Punkt."),
    ("Der Punkt ist wichtig", "Der Punkt ist wichtig"),
    ("Remove the comma", "Remove the comma"),
    ("Punkt eins ist die Zeit", "Punkt eins ist die Zeit"),
    ("Setz hier ein Fragezeichen", "Setz hier ein Fragezeichen"),
    ("We need three things colon milk", "We need three things: milk"),
    ("Der Kurs Klammer auf Teil zwei Klammer zu beginnt", "Der Kurs (Teil zwei) beginnt"),
    ("Er kommt für eine lange period of time", "Er kommt für eine lange period of time"),
    // The sign is a thing that somebody describes.
    ("Das ist ein sehr guter Punkt.", "Das ist ein sehr guter Punkt."),
    ("Guter Punkt.", "Guter Punkt."),
    ("Wichtiger Punkt: Wir brauchen mehr Zeit.", "Wichtiger Punkt: Wir brauchen mehr Zeit."),
    ("Kommen wir zum nächsten wichtigen Punkt.", "Kommen wir zum nächsten wichtigen Punkt."),
    ("That covers our notice period.", "That covers our notice period."),
    ("Da steht ein großes Fragezeichen dahinter.", "Da steht ein großes Fragezeichen dahinter."),
    ("There is a big question mark over this plan.", "There is a big question mark over this plan."),
    ("Da steht das falsche Komma am Ende.", "Da steht das falsche Komma am Ende."),
    ("The screening finds colon cancer early.", "The screening finds colon cancer early."),
    // These are commands, although they look alike.
    ("Ich habe das gekauft Punkt", "Ich habe das gekauft."),
    ("Ich finde das sehr gut Komma aber teuer", "Ich finde das sehr gut, aber teuer"),
    ("Kannst du das heute noch machen Fragezeichen", "Kannst du das heute noch machen?"),
    ("Machst du das heute Fragezeichen", "Machst du das heute?"),
    ("Danke Ausrufezeichen", "Danke!"),
    ("Das ist mir egal Punkt", "Das ist mir egal."),
    ("That is good period", "That is good."),
    ("Is that right question mark", "Is that right?"),
    // "das" is no article of "Punkt", and "den" none of "Komma".
    ("So machen wir das Punkt", "So machen wir das."),
    ("Ich kenne die Punkt Wir reden morgen", "Ich kenne die. Wir reden morgen"),
    ("Frag den Komma der weiß das Punkt", "Frag den, der weiß das."),
    ("Dann nimm den Punkt raus.", "Dann nimm den Punkt raus."),
    ("Siehst du das Komma?", "Siehst du das Komma?"),
    // The voice went up: it is a question already.
    ("Passt das Fragezeichen?", "Passt das?"),
    ("Can you do that question mark?", "Can you do that?"),
    ("Das Fragezeichen fehlt.", "Das Fragezeichen fehlt."),
    ("Kennst du die Fragezeichen?", "Kennst du die?"),
    ("Ich höre die drei Fragezeichen gern.", "Ich höre die drei Fragezeichen gern."),
    ("Kommst du um drei Fragezeichen", "Kommst du um drei?"),
    ("Das verstehe ich nicht ganz Punkt", "Das verstehe ich nicht ganz."),
    ("Die Liste ist jetzt komplett Punkt", "Die Liste ist jetzt komplett."),
    ("Das stimmt nicht ganz Komma aber fast", "Das stimmt nicht ganz, aber fast"),
    ("Geht das auch schneller Fragezeichen", "Geht das auch schneller?"),
    ("Wird das teuer Fragezeichen", "Wird das teuer?"),
    ("Mach das leiser Ausrufezeichen", "Mach das leiser!"),
    ("Gibt es den auch größer Fragezeichen", "Gibt es den auch größer?"),
    ("Ich will den sehen Punkt", "Ich will den sehen."),
    ("Ich kann den verstehen Punkt", "Ich kann den verstehen."),
    ("Nimm den offenen Punkt noch auf.", "Nimm den offenen Punkt noch auf."),
    ("Da fehlt ein großes Fragezeichen.", "Da fehlt ein großes Fragezeichen."),
    ("Nimm den letzten guten Punkt raus.", "Nimm den letzten guten Punkt raus."),
])
func signsAreSpoken(raw: String, expected: String) {
    #expect(Spoken.signs(in: raw) == expected)
}

@Test(arguments: [
    ("Wir brauchen drei Sachen: erstens Milch, zweitens Brot und drittens Butter.", "Wir brauchen drei Sachen:\n1. Milch\n2. Brot\n3. Butter"),
    ("Erstens rufe ich Anna an. Zweitens schreibe ich die Rechnung.", "1. Rufe ich Anna an\n2. Schreibe ich die Rechnung"),
    ("We need: first, milk, second, bread, and third, butter.", "We need:\n1. Milk\n2. Bread\n3. Butter"),
    ("First we met Anna. The second time was better.", "First we met Anna. The second time was better."),
    ("Zweitens ist das egal.", "Zweitens ist das egal."),
    ("Einkauf: Stichpunkt Milch, Stichpunkt Brot.", "Einkauf:\n- Milch\n- Brot"),
    ("Shopping: bullet point milk, bullet point bread", "Shopping:\n- Milk\n- Bread"),
    ("Shopping list: bullet point milk bullet point bread bullet point eggs.", "Shopping list:\n- Milk\n- Bread\n- Eggs"),
    ("Einkauf Stichpunkt Milch Stichpunkt Brot", "Einkauf:\n- Milch\n- Brot"),
    ("I went through it bullet point by bullet point.", "I went through it bullet point by bullet point."),
    ("Ich habe alles Stichpunkt für Stichpunkt notiert.", "Ich habe alles Stichpunkt für Stichpunkt notiert."),
    ("The first bullet point is good and the second bullet point is bad.", "The first bullet point is good and the second bullet point is bad."),
])
func listsAreWrittenAsLists(text: String, expected: String) {
    #expect(Spoken.lists(in: text) == expected)
}

// MARK: Everything together

private func composed(_ raw: String, app: String? = nil, _ change: (inout Composer) -> Void = { _ in }) async -> Composer.Result {
    var composer = Composer(words: [WordEntry(wrong: "Sorvia", word: "Zorvia")], snippets: snippets, style: StyleSettings())
    change(&composer)
    // Stands in for the model: a capital at the start and a full stop at the end.
    return await composer.compose(raw, app: app, clean: { text, _ in
        text.prefix(1).uppercased() + text.dropFirst() + (text.last.map { ".!?".contains($0) } ?? true ? "" : ".")
    }, rewrite: { text, instructions in "[\(instructions.contains("REGEL") ? "Regel" : "Medium")] \(text)" })
}

@Test func aDictationGoesThroughEveryStep() async {
    let result = await composed("hallo Anna neue Zeile ich schicke dir das Angebot von sorvia an meine Mailadresse. Press enter.")
    #expect(result.passage.plain == "Hallo Anna,\nich schicke dir das Angebot von Zorvia an hallo@example.com.")
    #expect(result.pressesReturn)
    #expect(result.edits > 0)
}

@Test func theToneDependsOnTheApp() async {
    let casual: (inout Composer) -> Void = { $0.style.tones[.personal] = .veryCasual }
    #expect(await composed("bis morgen Anna", app: "com.apple.MobileSMS", casual).passage.plain == "bis morgen anna")
    #expect(await composed("bis morgen Anna", app: "com.apple.mail", casual).passage.plain == "Bis morgen Anna.")
}

@Test func ownAssignmentsOfAppsWin() async {
    let result = await composed("bis morgen", app: "com.apple.mail") {
        $0.style.tones[.personal] = .casual
        $0.style.apps["com.apple.mail"] = .personal
    }
    #expect(result.passage.plain == "Bis morgen")
}

@Test func aTerminalNeverGetsALineBreak() async {
    let result = await composed("git status neue Zeile git log", app: "com.apple.Terminal")
    #expect(!result.passage.plain.contains("\n"))
}

@Test func withoutCleanupTheWordsStayAsSpoken() async {
    let result = await composed("ähm von sorvia Komma ja") { $0.style.cleanup = .none }
    #expect(result.passage.plain == "ähm von Zorvia, ja")
}

@Test func formattingCanBeSwitchedOff() async {
    let result = await composed("eins neue Zeile zwei. Press enter.") { $0.style.formats = false }
    #expect(result.passage.plain == "Eins neue Zeile zwei. Press enter.")
    #expect(!result.pressesReturn)
}

@Test func rulesAndMediumNeedTheLargeModel() async {
    #expect(await composed("ja") { $0.style.cleanup = .medium }.passage.plain == "[Medium] Ja.")
    #expect(await composed("ja", app: "com.apple.mail") { $0.style.rules[.email] = "REGEL: Sieze immer." }.passage.plain == "[Regel] Ja.")
    #expect(await composed("ja", app: "com.apple.Notes") { $0.style.rules[.email] = "REGEL" }.passage.plain == "Ja.")
}

@Test func aFailedRewriteKeepsTheCleanText() async {
    struct Failure: Error {}
    var style = StyleSettings()
    style.cleanup = .medium
    let result = await Composer(words: [], snippets: [], style: style)
        .compose("gut", app: nil, clean: { text, _ in text }, rewrite: { _, _ in throw Failure() })
    #expect(result.passage.plain == "gut")
}

@Test func styleSettingsAreStoredAndForgiving() throws {
    let folder = temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    #expect(try StyleSettings.load(from: folder) == StyleSettings())
    var style = StyleSettings()
    style.tones[.work] = .excited
    style.rules[.email] = "Sieze immer."
    style.cleanup = .medium
    style.apps["com.example"] = .personal
    try style.save(to: folder)
    #expect(try StyleSettings.load(from: folder) == style)
}

@Test func aTransformCanRunOnEverything() async {
    var composer = Composer(words: [], snippets: [], style: StyleSettings())
    #expect(!composer.needsRewrite(app: "com.apple.mail"))
    composer.always = "Make it short."
    #expect(composer.needsRewrite(app: "com.apple.mail"))
    #expect(composer.needsRewrite(app: "com.apple.Terminal"))
    let result = await composer.compose("Das ist ein langer Text.", app: "com.apple.mail", clean: { text, _ in text }) { text, instructions in
        instructions.contains("Make it short.") ? "Kurz." : text
    }
    #expect(result.passage.plain == "Kurz.")
    // When the model fails, the text arrives as it was.
    struct Broken: Error {}
    let kept = await composer.compose("Das bleibt.", app: nil, clean: { text, _ in text }) { _, _ in throw Broken() }
    #expect(kept.passage.plain == "Das bleibt.")
}
