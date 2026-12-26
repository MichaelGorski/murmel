import AppKit
import MurmelCore
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import Murmel

/// Stands in for a drag with the mouse.
private final class Drag: NSObject, NSDraggingInfo {
    let window: NSWindow
    let location: NSPoint
    let pasteboard: NSPasteboard

    init(_ window: NSWindow, _ location: NSPoint, _ pasteboard: NSPasteboard) {
        self.window = window
        self.location = location
        self.pasteboard = pasteboard
    }

    var draggingDestinationWindow: NSWindow? { window }
    var draggingSourceOperationMask: NSDragOperation { [.copy, .move, .generic, .link] }
    var draggingLocation: NSPoint { location }
    var draggedImageLocation: NSPoint { location }
    var draggedImage: NSImage? { nil }
    var draggingPasteboard: NSPasteboard { pasteboard }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(
        options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
}

/// Lets go of `objects` at a point counted from the top left corner. Returns whether anything took them.
@MainActor private func drop(_ objects: [any NSPasteboardWriting], at point: CGPoint, in window: NSWindow) async throws -> Bool {
    let pasteboard = NSPasteboard(name: .init("murmel-test-\(UUID())"))
    defer { pasteboard.releaseGlobally() }
    pasteboard.clearContents()
    #expect(pasteboard.writeObjects(objects))
    readDrops { pasteboard }
    let content = try #require(window.contentView)
    let location = NSPoint(x: point.x, y: content.bounds.height - point.y)
    let drag = Drag(window, location, pasteboard)
    /// SwiftUI puts invisible targets beside its content, so all views under the pointer count, the innermost first.
    func targets(_ view: NSView) -> [NSView] {
        view.subviews.reversed().flatMap(targets)
            + (!view.registeredDraggedTypes.isEmpty && view.bounds.contains(view.convert(location, from: nil)) ? [view] : [])
    }
    for target in targets(content) where target.draggingEntered(drag) != [] {
        _ = target.draggingUpdated(drag)
        guard target.prepareForDragOperation(drag), target.performDragOperation(drag) else { continue }
        target.concludeDragOperation(drag)
        try await Task.sleep(for: .milliseconds(400))
        return true
    }
    return false
}

@MainActor @Test func projectsTakeFilesAndPictures() async throws {
    let library = FileManager.default.temporaryDirectory.appending(path: "murmel-\(UUID())", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: library) }
    let model = AppModel(library: library, dictations: [Dictation(date: .now, app: nil, raw: "a", text: "a")])
    let first = try #require(model.projects.create("A")), second = try #require(model.projects.create("B"))
    let file = library.appending(path: "Datei.txt")
    try Data("x".utf8).write(to: file)

    let host = NSHostingView(rootView: MainWindow(model: model))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 700), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.layoutIfNeeded()
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(300))

    // The second project in the sidebar.
    #expect(try await drop([file as NSURL], at: CGPoint(x: 100, y: 449), in: window))
    #expect(model.projects.files[second.id]?.map(\.lastPathComponent) == ["Datei.txt"])
    #expect(model.projects.files[first.id]?.isEmpty == true)

    // The page of the first one.
    model.show(.project(first.id))
    try await Task.sleep(for: .milliseconds(300))
    // As from a web page: the address and the picture.
    let picture = NSPasteboardItem()
    picture.setString("https://example.com/a.png", forType: .URL)
    picture.setData(Data([1]), forType: .png)
    #expect(try await drop([picture], at: CGPoint(x: 650, y: 400), in: window))
    #expect(model.projects.files[first.id]?.count == 1)
    // macOS knows the type of an entry from the Info.plist of the installed app.
    if UTType("local.murmel.entry")?.conforms(to: .data) == true {
        let entry = NSPasteboardItem()
        entry.setData(try JSONEncoder().encode(DraggedEntry(item: model.entries[0].id, text: "a")), forType: .init("local.murmel.entry"))
        #expect(try await drop([entry], at: CGPoint(x: 650, y: 400), in: window))
        #expect(model.projects.project(of: model.entries[0].id)?.id == first.id)
    }

    // The line "Projects" makes a new one for what is dropped there.
    #expect(try await drop([file as NSURL], at: CGPoint(x: 100, y: 383), in: window))
    #expect(model.projects.all.map(\.name) == ["A", "B", "New Project"])
    #expect(model.page == .project(model.projects.all[2].id))
}

@MainActor @Test func tenThousandDictationsStayFast() throws {
    let now = Date.now
    let many = (0..<10_000).map { Dictation(date: now.addingTimeInterval(Double($0) * -1_800), app: "Mail", raw: "a", text: "Diktat Nummer \($0) mit ein paar Wörtern mehr.") }
    let model = AppModel(library: FileManager.default.temporaryDirectory.appending(path: "murmel-none-\(UUID())"), dictations: many)
    let clock = ContinuousClock()
    let grouping = clock.measure { #expect(Day.group(model.entries).count > 200) }
    let searching = clock.measure { #expect(model.entries.count { $0.matches("nummer 9999") } == 1) }
    let drawing = clock.measure {
        let host = NSHostingView(rootView: HomePage(model: model))
        host.frame.size = CGSize(width: 900, height: 700)
        host.layoutSubtreeIfNeeded()
    }
    print("10,000 dictations: grouping \(grouping), search \(searching), first layout \(drawing)")
    #expect(grouping < .milliseconds(300) && searching < .milliseconds(600) && drawing < .seconds(2))
}
