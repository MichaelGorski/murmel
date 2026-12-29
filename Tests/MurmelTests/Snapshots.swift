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

/// A finished meeting in a folder of its own.
@discardableResult func sampleMeeting(in library: URL, start: Date = .now.addingTimeInterval(-7_200), title: String = "Launch of the new website") throws -> Meeting {
    let meeting = try Meeting.create(
        MeetingInfo(
            title: title, start: start, end: start.addingTimeInterval(1_980), app: "Microsoft Teams",
            attendees: ["Anna Weber", "Jonas Klein"]), in: library)
    let transcript = Transcript(
        speakers: [
            Speaker(id: 0, name: "Michael"), Speaker(id: 1, name: "Anna"),
            Speaker(id: 2, guess: NameGuess(name: "Jonas", source: .introduction, quote: "Hi, I'm Jonas, I do the development.")),
            Speaker(id: 3),
        ],
        turns: [
            Turn(id: 1, speaker: 0, start: 0, end: 6, text: "Good morning everyone, good to have you all here. Today is about the launch of the new website."),
            Turn(id: 2, speaker: 1, start: 8, end: 11, text: "Good morning, this is Anna. I take care of the texts."),
            Turn(id: 3, speaker: 2, start: 12, end: 15, text: "Hi, I'm Jonas, I do the development."),
            Turn(id: 4, speaker: 3, start: 17, end: 28, text: "We had planned 12,000 euros at first. The management approved 14,000 yesterday."),
            Turn(id: 5, speaker: 2, start: 30, end: 38, text: "That helps. Then we can build in the booking calendar right away. I expect six working days for it."),
            Turn(id: 6, speaker: 0, start: 40, end: 44, text: "Good, then 16 February is our date."),
        ])
    try meeting.save(transcript)
    try meeting.save(notes: "Settle the budget\nWho takes the photos?")
    try meeting.add(
        Summary(
            title: "Launch of the new website",
            overview: "The new website goes live on 16 February, with the booking calendar. The budget was raised to 14,000 euros.",
            decisions: [
                .init(text: "The booking calendar is part of the first version.", turns: [5]),
                .init(text: "The website goes live on 16 February.", turns: [6]),
            ],
            tasks: [
                .init(person: "Anna", due: "15 January", point: .init(text: "Deliver all texts", turns: [2])),
                .init(person: "Jonas", due: "Friday", point: .init(text: "Set up the test server", turns: [5])),
            ],
            questions: [.init(text: "Who takes the photos?", turns: [4])],
            topics: [
                .init(title: "Budget", points: [
                    .init(text: "The management approved 14,000 euros, 2,000 more than planned.", turns: [4], doubtful: ["2000"])
                ])
            ]), transcript: transcript)
    return meeting
}

private func words(_ count: Int) -> String { Array(repeating: "word", count: count).joined(separator: " ") }

/// A few months of work.
@MainActor func sampleModel(in library: URL) async throws -> AppModel {
    let now = Date.now, day = 86_400.0
    var dictations = [
        Dictation(date: now.addingTimeInterval(-900), app: "Mail", bundle: "com.apple.mail", raw: "ähm wir treffen uns am dienstag nein am mittwoch", text: "Wir treffen uns am Mittwoch.", seconds: 3.1, edits: 6),
        Dictation(date: now.addingTimeInterval(-1_500), app: "Notes", bundle: "com.apple.Notes", raw: "", text: "", seconds: 7, state: .cancelled),
        Dictation(date: now.addingTimeInterval(-3_000), app: "Slack", bundle: "com.tinyspeck.slackmacgap", raw: "um could you send me the the file from Monday no Tuesday", text: "Could you send me the file from Tuesday?", seconds: 2),
        Dictation(
            date: now.addingTimeInterval(-90_000), app: "Notes", bundle: "com.apple.Notes", raw: "a",
            text: String(repeating: "The booking page still needs a calendar, so that customers see free dates. ", count: 6), seconds: 34),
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
    for (days, title) in [(6, "Weekly"), (8, "Offer for Weber Dental"), (13, "Weekly"), (15, "Photos for the website"), (20, "Weekly"), (29, "Kickoff"), (36, "Planning")] {
        try sampleMeeting(in: meetings, start: now.addingTimeInterval(-Double(days) * day), title: title)
    }
    try WordList(folder: library).add([WordEntry(word: "Murmel"), WordEntry(word: "Weber"), WordEntry(wrong: "Gosti", word: "Ghostty"), WordEntry(wrong: "Super Base", word: "Supabase")])
    try SnippetStore(folder: library).save([
        Snippet(trigger: "my address", text: "Musterstraße 12\n10115 Berlin"), Snippet(trigger: "booking link", text: "https://example.com/book"),
        Snippet(trigger: "mail signature", text: "Kind regards\nThomas"),
    ])
    let calendar = MeetingCalendar(
        upcoming: [
            UpcomingEvent(id: "1", title: "Website review", start: now.addingTimeInterval(720), end: now.addingTimeInterval(2_520), attendees: ["Anna Weber", "Jonas Klein"], link: URL(string: "https://meet.google.com/abc-defg-hij")),
            UpcomingEvent(id: "2", title: "Tax adviser", start: now.addingTimeInterval(day), end: now.addingTimeInterval(day + 1_800), attendees: [], link: nil),
        ], isAllowed: true)
    let preferences = testPreferences()
    preferences.closedBanners = ["setup"]
    let model = AppModel(library: library, dictations: dictations, preferences: preferences, calendar: calendar)
    model.status = .ready
    await model.meetings.load()
    let first = try #require(model.notes.create(with: "Ideas for the launch\n•\tShort video with Anna\n•\tNewsletter on 16 February\n☐\tOrder the photos\n☑\tApprove the texts"))
    _ = model.notes.create(with: "Questions for the tax adviser\nVAT for customers in Switzerland?")
    model.notes.pin(first)

    let website = try #require(model.projects.create("Website")), office = try #require(model.projects.create("Weber Dental")), app = try #require(model.projects.create("Murmel"))
    model.projects.set(.orange, for: office)
    model.projects.set(.teal, for: app)
    let picture = library.appending(path: "Screenshot.png")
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
    model.search = "booking calendar"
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
    try await snapshot("settings-models-dark", dark: true, SettingsSheet(model: model, page: .models, customModels: models))
    try await snapshot("settings-shortcuts-dark", dark: true, SettingsSheet(model: model, page: .shortcuts))
    let guess = Speaker(id: 2, guess: NameGuess(name: "Jonas", source: .introduction, quote: "Hi, I'm Jonas, I do the development."))
    try await snapshot("name", NameEditor(speaker: guess, attendees: ["Anna Weber", "Jonas Klein"]) { _ in })
    try await snapshot(
        "call", PromptView(
            prompt: Prompt(title: "Microsoft Teams is in a call", detail: "Ask the others before you record.", action: "Take Notes",
                second: ("Copy Question", {}), dismiss: "Not Now"), accept: {}, close: {}))
    model.transformer.show(.init(before: "hey thomas i need that offer till friday could you maybe send it", after: "Hi Thomas, I need the offer by Friday. Could you send it?", transform: Transform.builtIn[0]))
    try await snapshot("changes", size: CGSize(width: 560, height: 420), ChangesWindow(model: model))
    let note = try #require(model.notes.create(with: "Shopping\n☐\tMilk\n☑\tBread"))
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
    bar.purpose = .note("Idea")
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
