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
    try await Task.sleep(for: .milliseconds(700))
    let capture = try Process.run(
        URL(filePath: "/usr/sbin/screencapture"),
        arguments: ["-x", "-o", "-l\(window.windowNumber)", URL(filePath: folder).appending(path: "\(name).png").path])
    capture.waitUntilExit()
}

@MainActor @Test func pillShowsEveryState() async throws {
    let model = PillModel()
    for step in 0..<18 { model.add(level: abs(sin(Float(step)))) }
    for (name, content) in [
        ("pill-hold", PillContent.recording(handsFree: false)), ("pill-tap", .recording(handsFree: true)),
        ("pill-working", .working), ("pill-message", .message("Copied. Press ⌘V")),
    ] {
        model.content = content
        try await snapshot(name, PillView(model: model).background(.gray.opacity(0.3)))
    }
}

@MainActor @Test func permissionsFitTheWindow() async throws {
    try await snapshot("permissions", PermissionsView())
    try await snapshot("settings", GeneralSettings().frame(width: 520).fixedSize(horizontal: false, vertical: true))
}

/// A finished German meeting in a folder of its own.
private func sampleMeeting(in library: URL) throws {
    let start = Date(timeIntervalSince1970: 1_797_930_000)
    let meeting = try Meeting.create(
        MeetingInfo(
            title: "Start der neuen Webseite", start: start, end: start.addingTimeInterval(1_980), app: "Microsoft Teams",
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
}

private let dictations = [
    Dictation(date: .now.addingTimeInterval(-900), app: "Mail", raw: "ähm wir treffen uns am dienstag nein am mittwoch", text: "Wir treffen uns am Mittwoch."),
    Dictation(date: .now.addingTimeInterval(-3_000), app: "Slack", raw: "Please send me the file.", text: "Please send me the file."),
    Dictation(
        date: .now.addingTimeInterval(-90_000), app: "Notes", raw: "a",
        text: String(repeating: "Die Buchungsfunktion braucht noch einen Kalender, damit Kunden freie Termine sehen. ", count: 6)),
]

@MainActor @Test func mainWindowShowsEveryPage() async throws {
    let library = FileManager.default.temporaryDirectory.appending(path: "murmel-\(UUID())", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: library) }
    let size = CGSize(width: 1080, height: 700)
    try await snapshot("home-empty", size: size, MainWindow(model: AppModel(library: library)))

    try sampleMeeting(in: library.appending(path: "Meetings"))
    let model = AppModel(library: library, dictations: dictations)
    await model.meetings.load()
    #expect(model.entries.count == 4)
    #expect(model.meetings.working.isEmpty)
    let entry = try #require(model.meetings.entries.first), item = LibraryEntry.meeting(entry).id

    let website = try #require(model.projects.create("Website")), app = try #require(model.projects.create("Murmel"))
    let picture = library.appending(path: "Bildschirmfoto.png")
    try #require(NSImage(systemSymbolName: "photo", accessibilityDescription: nil)?.tiffRepresentation).write(to: picture)
    model.projects.drop([.entry(DraggedEntry(item: item, text: "")), .file(picture), .picture(Data([1]), .png)], on: website)
    model.projects.move([.dictation(dictations[0].date)], to: app)
    #expect(model.projects.project(of: item)?.id == website.id)
    #expect(model.projects.files[website.id]?.count == 2)

    try await snapshot("home", size: size, MainWindow(model: model))
    try await snapshot("home-dark", size: size, dark: true, MainWindow(model: model))
    model.show(.project(website.id))
    try await snapshot("project", size: size, MainWindow(model: model))
    model.search = "Buchungsfunktion"
    try await snapshot("search", size: size, MainWindow(model: model))
    model.show(.home)

    model.meetings.selection = entry.id
    try await snapshot("main-summary", size: size, MainWindow(model: model))
    try await snapshot("main-summary-dark", size: size, dark: true, MainWindow(model: model))
    model.meetings.recording = .init(
        meeting: entry.meeting, start: .now.addingTimeInterval(-75), turns: entry.meeting.transcript!.turns, app: "com.microsoft.teams2")
    try await snapshot("main-recording", size: size, MainWindow(model: model))
}

@MainActor @Test func namesAndCallsAreShown() async throws {
    let guess = Speaker(id: 2, guess: NameGuess(name: "Jonas", source: .introduction, quote: "Hallo, ich bin Jonas, ich mache die Entwicklung."))
    try await snapshot("name", NameEditor(speaker: guess, attendees: ["Anna Weber", "Jonas Klein"]) { _ in })
    try await snapshot(
        "call", PromptView(
            prompt: Prompt(title: "Microsoft Teams is in a call", detail: "Ask the others before you record.", action: "Take Notes",
                second: ("Copy Question", {}), dismiss: "Not Now"), accept: {}, close: {}))
}
