import AppKit
import MurmelCore
import SwiftUI
import Testing
@testable import Murmel

/// Draws a view. With MURMEL_SNAPSHOTS set to a folder, the window appears for a moment and its picture is saved there.
@MainActor func snapshot(_ name: String, size: CGSize? = nil, dark: Bool = false, _ view: some View) async throws {
    let host = NSHostingView(rootView: view)
    host.frame.size = size ?? host.fittingSize
    let window = NSWindow(
        contentRect: host.frame, styleMask: size == nil ? [.titled] : [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    if size != nil {
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
    }
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = host
    window.layoutIfNeeded()
    defer { window.close() }
    guard let folder = ProcessInfo.processInfo.environment["MURMEL_SNAPSHOTS"] else {
        try await Task.sleep(for: .milliseconds(50))
        let picture = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        return host.cacheDisplay(in: host.bounds, to: picture)
    }
    NSApplication.shared.setActivationPolicy(.accessory)
    window.orderFrontRegardless()
    // Beside the screen, so that the pictures do not disturb anybody who is working.
    window.setFrameOrigin(NSPoint(x: -4_000, y: 200))
    try await Task.sleep(for: .milliseconds(450))
    let capture = try Process.run(
        URL(filePath: "/usr/sbin/screencapture"),
        arguments: ["-x", "-o", "-l\(window.windowNumber)", URL(filePath: folder).appending(path: "\(name).png").path])
    capture.waitUntilExit()
}

/// A finished German meeting in a folder of its own.
@discardableResult func sampleMeeting(in library: URL, start: Date = .now.addingTimeInterval(-7_200), title: String = "Start der neuen Webseite") throws -> Meeting {
    let meeting = try Meeting.create(
        MeetingInfo(
            title: title, start: start, end: start.addingTimeInterval(1_980), app: "Microsoft Teams",
            attendees: ["Anna Weber", "Jonas Klein"]), in: library)
    let transcript = Transcript(
        speakers: [
            Speaker(id: 0, name: "Michael"), Speaker(id: 1, name: "Anna"),
            Speaker(id: 2, guess: NameGuess(name: "Jonas", source: .introduction, quote: "Hallo, ich bin Jonas, ich mache die Entwicklung.")),
            Speaker(id: 3),
        ],
        turns: [
            Turn(id: 1, speaker: 0, start: 0, end: 6, text: "Guten Morgen zusammen, schön, dass alle da sind. Wir sprechen heute über den Start der neuen Webseite."),
            Turn(id: 2, speaker: 1, start: 8, end: 11, text: "Guten Morgen, hier ist Anna. Ich kümmere mich um die Texte."),
            Turn(id: 3, speaker: 2, start: 12, end: 15, text: "Hallo, ich bin Jonas, ich mache die Entwicklung."),
            Turn(id: 4, speaker: 3, start: 17, end: 28, text: "Wir hatten ursprünglich 12.000 € eingeplant. Die Geschäftsführung hat gestern 14.000 € freigegeben."),
            Turn(id: 5, speaker: 2, start: 30, end: 38, text: "Das hilft. Dann können wir die Buchungsfunktion gleich mit einbauen. Ich schätze dafür sechs Arbeitstage."),
            Turn(id: 6, speaker: 0, start: 40, end: 44, text: "Gut, dann ist der 16. Februar unser Termin."),
        ])
    try meeting.save(transcript)
    try meeting.save(notes: "Budget klären\nWer macht die Fotos?")
    try meeting.add(
        Summary(
            title: "Start der neuen Webseite",
            overview: "Die neue Webseite geht am 16. Februar mit der Buchungsfunktion online. Das Budget wurde auf 14.000 € erhöht.",
            decisions: [
                .init(text: "Die Buchungsfunktion kommt in die erste Version.", turns: [5]),
                .init(text: "Die Webseite geht am 16. Februar online.", turns: [6]),
            ],
            tasks: [
                .init(person: "Anna", due: "15. Januar", point: .init(text: "Alle Texte liefern", turns: [2])),
                .init(person: "Jonas", due: "Freitag", point: .init(text: "Den Testserver aufsetzen", turns: [5])),
            ],
            questions: [.init(text: "Wer macht die Fotos?", turns: [4])],
            topics: [
                .init(title: "Budget", points: [
                    .init(text: "Die Geschäftsführung hat 14.000 € freigegeben, 2.000 € mehr als geplant.", turns: [4], doubtful: ["2000"])
                ])
            ]), transcript: transcript)
    return meeting
}

private func words(_ count: Int) -> String { Array(repeating: "Wort", count: count).joined(separator: " ") }

/// A few months of work.
@MainActor func sampleModel(in library: URL) async throws -> AppModel {
    let now = Date.now, day = 86_400.0
    var dictations = [
        Dictation(date: now.addingTimeInterval(-900), app: "Mail", bundle: "com.apple.mail", raw: "ähm wir treffen uns am dienstag nein am mittwoch", text: "Wir treffen uns am Mittwoch.", seconds: 3.1, edits: 6),
        Dictation(date: now.addingTimeInterval(-1_500), app: "Notes", bundle: "com.apple.Notes", raw: "", text: "", seconds: 7, state: .cancelled),
        Dictation(date: now.addingTimeInterval(-3_000), app: "Slack", bundle: "com.tinyspeck.slackmacgap", raw: "Please send me the file.", text: "Please send me the file.", seconds: 2),
        Dictation(
            date: now.addingTimeInterval(-90_000), app: "Notes", bundle: "com.apple.Notes", raw: "a",
            text: String(repeating: "Die Buchungsfunktion braucht noch einen Kalender, damit Kunden freie Termine sehen. ", count: 6), seconds: 34),
    ]
    for step in 2..<100 where step % 7 != 0 && step % 5 != 3 {
        let count = 40 + (step * 37) % 420
        dictations.append(
            Dictation(
                date: now.addingTimeInterval(-Double(step) * day), app: ["Mail", "Slack", "Safari", "Pages"][step % 4],
                bundle: ["com.apple.mail", "com.tinyspeck.slackmacgap", "com.apple.Safari", "com.apple.iWork.Pages"][step % 4], raw: words(count), text: words(count), seconds: Double(count) / 2.3, edits: count / 12))
    }
    try DictationSounds(folder: library).save([Float](repeating: 0.1, count: 16_000 * 2), for: dictations[1].date)
    try DictationSounds(folder: library).save([Float](repeating: 0.1, count: 16_000 * 2), for: dictations[0].date)

    let meetings = library.appending(path: "Meetings")
    try sampleMeeting(in: meetings)
    for (days, title) in [(6, "Jour fixe"), (8, "Angebot Praxis Weber"), (13, "Jour fixe"), (15, "Fotos für die Webseite"), (20, "Jour fixe"), (29, "Kickoff"), (36, "Planung")] {
        try sampleMeeting(in: meetings, start: now.addingTimeInterval(-Double(days) * day), title: title)
    }
    try WordList(folder: library).add([WordEntry(word: "Murmel"), WordEntry(word: "Weber"), WordEntry(wrong: "Gosti", word: "Ghostty"), WordEntry(wrong: "Super Base", word: "Supabase")])
    try SnippetStore(folder: library).save([
        Snippet(trigger: "meine Adresse", text: "Musterstraße 12\n10115 Berlin"), Snippet(trigger: "Terminlink", text: "https://example.com/termin"),
        Snippet(trigger: "Mail Signatur", text: "Viele Grüße\nMichael"),
    ])
    let calendar = MeetingCalendar(
        upcoming: [
            UpcomingEvent(id: "1", title: "Abstimmung Webseite", start: now.addingTimeInterval(720), end: now.addingTimeInterval(2_520), attendees: ["Anna Weber", "Jonas Klein"], link: URL(string: "https://meet.google.com/abc-defg-hij")),
            UpcomingEvent(id: "2", title: "Steuerberater", start: now.addingTimeInterval(day), end: now.addingTimeInterval(day + 1_800), attendees: [], link: nil),
        ], isAllowed: true)
    let model = AppModel(library: library, dictations: dictations, calendar: calendar)
    await model.meetings.load()
    let first = try #require(model.notes.create(with: "Ideen für den Start\n•\tKurzes Video mit Anna\n•\tNewsletter am 16. Februar\n☐\tFotos bestellen\n☑\tTexte freigeben"))
    _ = model.notes.create(with: "Fragen an den Steuerberater\nUmsatzsteuer für Kunden in der Schweiz?")
    model.notes.pin(first)

    let website = try #require(model.projects.create("Website")), office = try #require(model.projects.create("Praxis Weber")), app = try #require(model.projects.create("Murmel"))
    model.projects.set(.orange, for: office)
    model.projects.set(.teal, for: app)
    let picture = library.appending(path: "Bildschirmfoto.png")
    try #require(NSImage(systemSymbolName: "photo", accessibilityDescription: nil)?.tiffRepresentation).write(to: picture)
    let ids = model.meetings.entries.map { EntryID.meeting($0.meeting.folder.lastPathComponent) }
    model.projects.drop([.entry(DraggedEntry(item: ids[0], text: "")), .file(picture), .picture(Data([1]), .png)], on: website)
    model.projects.move([ids[1], ids[3], ids[4], .note(first.id)], to: website)
    model.projects.move([ids[2], ids[6]], to: office)
    model.projects.move([.dictation(dictations[0].date)], to: app)
    return model
}

func temporaryLibrary() -> URL { FileManager.default.temporaryDirectory.appending(path: "murmel-\(UUID())", directoryHint: .isDirectory) }

@MainActor @Test func everyPageIsDrawn() async throws {
    let library = temporaryLibrary()
    defer { try? FileManager.default.removeItem(at: library) }
    let model = try await sampleModel(in: library)
    #expect(model.meetings.working.isEmpty)
    #expect(model.entries.count { $0.kind == .meeting } == 8 && model.entries.count { $0.kind == .note } == 2)
    try await drawPages(of: model, dark: false)
    try await snapshot("home-empty", size: pageSize, MainWindow(model: AppModel(library: library)))
}

@MainActor @Test func everyPageIsDrawnInTheDark() async throws {
    let library = temporaryLibrary()
    defer { try? FileManager.default.removeItem(at: library) }
    let model = try await sampleModel(in: library)
    try await drawPages(of: model, dark: true)
    let entry = try #require(model.meetings.entries.first)
    model.meetings.recording = .init(meeting: entry.meeting, start: .now.addingTimeInterval(-75), turns: entry.meeting.transcript!.turns, app: "com.microsoft.teams2")
    try await snapshot("recording", size: pageSize, MainWindow(model: model))
}

private let pageSize = CGSize(width: 1180, height: 780)

@MainActor private func drawPages(of model: AppModel, dark: Bool) async throws {
    let suffix = dark ? "-dark" : ""
    for page in Page.main + [.project(model.projects.all[2].id)] {
        model.show(page)
        try await snapshot(page.name.lowercased() + suffix, size: pageSize, dark: dark, MainWindow(model: model))
    }
    model.search = "Buchungsfunktion"
    model.isSearching = true
    try await snapshot("search" + suffix, size: pageSize, dark: dark, MainWindow(model: model))
    model.show(.meetings)
    model.meetings.selection = model.meetings.entries.first?.id
    try await snapshot("meeting" + suffix, size: pageSize, dark: dark, MainWindow(model: model))
}

@MainActor @Test func settingsAndCardsAreDrawn() async throws {
    let library = temporaryLibrary()
    defer { try? FileManager.default.removeItem(at: library) }
    let model = AppModel(library: library)
    let models = CustomModels(folder: library.appending(path: "models"))
    try FileManager.default.createDirectory(at: models.folder, withIntermediateDirectories: true)
    for (name, start, size) in [("ggml-large-v3-turbo.bin", "lmgg", 1_624_555_275), ("Llama-3.2-3B-Instruct-Q4_K_M.gguf", "GGUF", 2_019_377_696)] {
        try Data(start.utf8).write(to: models.file(name))
        let file = try FileHandle(forWritingTo: models.file(name))
        try file.truncate(atOffset: UInt64(size))
        try file.close()
    }
    for page in SettingsPage.allCases { try await snapshot("settings-\(page.rawValue)", SettingsSheet(model: model, page: page, customModels: models)) }
    try await snapshot("settings-shortcuts-dark", dark: true, SettingsSheet(model: model, page: .shortcuts))
    let guess = Speaker(id: 2, guess: NameGuess(name: "Jonas", source: .introduction, quote: "Hallo, ich bin Jonas, ich mache die Entwicklung."))
    try await snapshot("name", NameEditor(speaker: guess, attendees: ["Anna Weber", "Jonas Klein"]) { _ in })
    try await snapshot(
        "call", PromptView(
            prompt: Prompt(title: "Microsoft Teams is in a call", detail: "Ask the others before you record.", action: "Take Notes",
                second: ("Copy Question", {}), dismiss: "Not Now"), accept: {}, close: {}))
    model.transformer.show(.init(before: "hey thomas ich brauch das angebot bis freitag", after: "Hallo Thomas, ich brauche das Angebot bitte bis Freitag.", transform: Transform.builtIn[0]))
    try await snapshot("changes", size: CGSize(width: 560, height: 420), ChangesWindow(model: model))
    let note = try #require(model.notes.create(with: "Einkauf\n☐\tMilch\n☑\tBrot"))
    try await snapshot("note-window", size: CGSize(width: 420, height: 460), NoteWindow(model: model, id: note.id))
    model.bar.purpose = .note(note.id)
    model.bar.isHandsFree = true
    model.bar.seconds = 12
    model.bar.show(.recording)
    for step in 0..<18 { model.bar.add(level: abs(sin(Float(step)))) }
    try await snapshot("note-speaking", size: CGSize(width: 420, height: 460), NoteWindow(model: model, id: note.id))
}

@MainActor @Test func theBarShowsEveryState() async throws {
    let library = temporaryLibrary()
    defer { try? FileManager.default.removeItem(at: library) }
    let model = AppModel(library: library), bar = model.bar
    func draw(_ name: String) async throws { try await snapshot("bar-\(name)", FlowBarView(model: model).background(.gray.opacity(0.45))) }
    try await draw("resting")
    bar.isHovered = true
    try await draw("hovered")
    bar.isHovered = false
    bar.show(.recording)
    for step in 0..<18 { bar.add(level: abs(sin(Float(step)))) }
    try await draw("hold")
    bar.isHandsFree = true
    bar.seconds = 83
    try await draw("hands-free")
    bar.isPaused = true
    try await draw("paused")
    bar.isPaused = false
    bar.isHandsFree = false
    bar.purpose = .command
    bar.show(.recording)
    try await draw("command")
    bar.purpose = .note("Idee")
    bar.isHandsFree = true
    try await draw("note")
    bar.isHandsFree = false
    bar.purpose = nil
    bar.show(.working("Writing"))
    try await draw("working")
    bar.tell("Shorter done", actions: [.init(title: "Changes") {}, .init(title: "Undo") {}])
    try await draw("message")
    bar.rest()
    let meeting = try sampleMeeting(in: library)
    model.meetings.recording = .init(meeting: meeting, start: .now.addingTimeInterval(-75))
    try await draw("meeting")
    bar.isHovered = true
    try await draw("meeting-hovered")
}
