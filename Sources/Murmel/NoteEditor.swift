import AppKit
import MurmelCore
import SwiftUI
import UniformTypeIdentifiers

/// The text of one note and what the buttons above it do.
@MainActor @Observable final class NoteEditorModel: NSObject, NSTextViewDelegate {
    enum Format: CaseIterable {
        case title, bold, italic, list, check

        var name: String {
            switch self {
            case .title: "Heading"
            case .bold: "Bold"
            case .italic: "Italic"
            case .list: "List"
            case .check: "To-do"
            }
        }
        var symbol: String {
            switch self {
            case .title: "textformat.size.larger"
            case .bold: "bold"
            case .italic: "italic"
            case .list: "list.bullet"
            case .check: "checklist"
            }
        }
    }

    /// What applies at the cursor.
    private(set) var active: Set<Format> = []
    @ObservationIgnored let view: NoteTextView
    @ObservationIgnored let scroll: NSScrollView
    @ObservationIgnored private var note: Note?
    @ObservationIgnored private var notes: Notes?
    @ObservationIgnored private var isChanged = false
    @ObservationIgnored private var saving: Task<Void, Never>?
    /// The state of the file that is shown here. TextEdit or another window can change it.
    @ObservationIgnored private var seen: Date?
    /// Pictures are made smaller than this; a photo of 12 megapixels has no place in a note.
    static let longestSide: CGFloat = 1_920

    override init() {
        let view = NoteTextView(usingTextLayoutManager: false)
        view.isRichText = true
        view.importsGraphics = true
        view.allowsUndo = true
        view.isAutomaticLinkDetectionEnabled = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: 14, height: 14)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.textContainer?.widthTracksTextView = true
        view.typingAttributes = NoteStyle.body
        self.view = view
        scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.documentView = view
        super.init()
        view.delegate = self
        view.setAccessibilityLabel("Note")
    }

    var plain: String { view.string.replacing("\u{FFFC}", with: "") }

    // MARK: File

    func open(_ note: Note, in notes: Notes) {
        self.note = note
        self.notes = notes
        notes.opened(self, for: note.id)
        seen = changeDate
        let content: NSAttributedString
        do { content = try notes.store.content(of: note) } catch {
            // An empty page over a note that cannot be read would be saved over it.
            view.isEditable = false
            notes.problem = error.localizedDescription
            return
        }
        view.isEditable = true
        view.textStorage?.setAttributedString(content)
        fitPictures()
        if content.length == 0 { view.typingAttributes = NoteStyle.title }
        view.undoManager?.removeAllActions()
        isChanged = false
        updateActive()
        // A new note waits for the first word.
        if content.length == 0 { Task { view.window?.makeFirstResponder(view) } }
    }

    func save() {
        saving?.cancel()
        guard isChanged, let note, let notes, let storage = view.textStorage else { return }
        // What does not work now, for example on a full disk, is tried again with the next change and when the window closes.
        guard notes.save(NSAttributedString(attributedString: storage), to: note, keepsOld: changeDate != seen) else { return }
        isChanged = false
        seen = changeDate
    }

    func close() {
        save()
        if let note { notes?.closed(self, for: note.id) }
    }

    /// Spoken words go in behind the cursor and replace nothing. Returns false when this note cannot be changed.
    func add(_ words: String) -> Bool {
        guard view.isEditable else { return false }
        let text = view.string as NSString, place = NSMaxRange(view.selectedRange())
        let before = text.substring(to: place), after = text.substring(from: place)
        let separator = NoteStyle.separator(after: before.last, isAtEnd: after.allSatisfy(\.isWhitespace))
        // Before a word, but not before a comma.
        let end = after.first.map { $0.isLetter || $0.isNumber } == true ? " " : ""
        // In the middle of a heading they belong to it.
        let attributes = separator == " " ? view.typingAttributes : NoteStyle.body
        view.breakUndoCoalescing()
        view.setSelectedRange(NSRange(location: place, length: 0))
        // The view gives new text the look of what is being typed, whatever the text brings along.
        view.typingAttributes = attributes
        view.insertText(separator + NoteStyle.written(words) + end, replacementRange: view.selectedRange())
        view.scrollRangeToVisible(view.selectedRange())
        updateActive()
        save()
        return true
    }

    private var changeDate: Date? { note.flatMap { (try? FileManager.default.attributesOfItem(atPath: $0.file.path))?[.modificationDate] as? Date } }

    /// Shows what another app wrote into the file in the meantime.
    func refresh() {
        guard !isChanged, let note, let notes, changeDate != seen, changeDate != nil else { return }
        open(note, in: notes)
    }

    func textDidChange(_ notification: Notification) {
        isChanged = true
        fitPictures()
        saving?.cancel()
        saving = Task {
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { save() }
        }
        updateActive()
    }

    func textViewDidChangeSelection(_ notification: Notification) { updateActive() }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        selector == #selector(NSResponder.insertNewline(_:)) ? continueLine() : false
    }

    // MARK: Format

    private static let marks: [Format: [String]] = [.list: ["•\t"], .check: ["☐\t", "☑\t"]]

    func apply(_ format: Format) {
        guard view.isEditable else { return }
        view.window?.makeFirstResponder(view)
        switch format {
        case .bold: change(.boldFontMask)
        case .italic: change(.italicFontMask)
        case .title: toggleTitle()
        case .list, .check: toggleMark(format)
        }
        updateActive()
    }

    private func change(_ trait: NSFontTraitMask) {
        let manager = NSFontManager.shared, isOn = active.contains(trait == .boldFontMask ? .bold : .italic)
        func changed(_ font: NSFont) -> NSFont { isOn ? manager.convert(font, toNotHaveTrait: trait) : manager.convert(font, toHaveTrait: trait) }
        let range = view.selectedRange()
        if range.length == 0 {
            view.typingAttributes[.font] = changed(view.typingAttributes[.font] as? NSFont ?? .systemFont(ofSize: NoteStyle.size))
            return
        }
        edit(range) { storage in
            storage.enumerateAttribute(.font, in: range) { font, part, _ in
                storage.addAttribute(.font, value: changed(font as? NSFont ?? .systemFont(ofSize: NoteStyle.size)), range: part)
            }
        }
    }

    private var paragraphs: NSRange { (view.string as NSString).paragraphRange(for: view.selectedRange()) }

    private func toggleTitle() {
        let attributes = active.contains(.title) ? NoteStyle.body : NoteStyle.title, range = paragraphs
        view.typingAttributes = attributes
        if range.length > 0 { edit(range) { $0.addAttributes(attributes, range: range) } }
    }

    /// Puts a sign in front of every chosen line, or takes it away when all have it.
    private func toggleMark(_ format: Format) {
        let range = paragraphs, text = (view.string as NSString).substring(with: range)
        let all = Self.marks.values.flatMap(\.self), own = Self.marks[format]!
        var lines = text.components(separatedBy: "\n")
        let hasEnd = lines.count > 1 && lines.last == ""
        if hasEnd { lines.removeLast() }
        let isOn = lines.allSatisfy { line in own.contains(where: line.hasPrefix) }
        // From the end, so that the places of the other lines stay right.
        var places: [(NSRange, String)] = [], start = range.location
        for line in lines {
            let old = all.first(where: line.hasPrefix) ?? ""
            places.append((NSRange(location: start, length: (old as NSString).length), isOn ? "" : own[0]))
            start += (line as NSString).length + 1
        }
        view.undoManager?.beginUndoGrouping()
        for (place, mark) in places.reversed() where view.shouldChangeText(in: place, replacementString: mark) {
            view.textStorage?.replaceCharacters(in: place, with: NSAttributedString(string: mark, attributes: NoteStyle.body))
            view.didChangeText()
        }
        view.undoManager?.endUndoGrouping()
        if lines == [""], !isOn { view.typingAttributes = NoteStyle.body }
    }

    /// Return goes on with the list, and ends it in an empty line. After a heading comes ordinary text.
    private func continueLine() -> Bool {
        let selection = view.selectedRange(), text = view.string as NSString
        let paragraph = text.paragraphRange(for: NSRange(location: selection.location, length: 0))
        let line = text.substring(with: paragraph).trimmingCharacters(in: .newlines)
        if let mark = Self.marks.values.flatMap(\.self).first(where: line.hasPrefix) {
            if line == mark {
                view.insertText("", replacementRange: NSRange(location: paragraph.location, length: (mark as NSString).length))
            } else {
                view.insertText(NSAttributedString(string: "\n" + (mark == "☑\t" ? "☐\t" : mark), attributes: NoteStyle.body), replacementRange: selection)
            }
            return true
        }
        guard active.contains(.title), selection.location >= paragraph.location + (line as NSString).length else { return false }
        view.insertText(NSAttributedString(string: "\n", attributes: NoteStyle.body), replacementRange: selection)
        view.typingAttributes = NoteStyle.body
        updateActive()
        return true
    }

    private func edit(_ range: NSRange, _ change: (NSTextStorage) -> Void) {
        guard let storage = view.textStorage, view.shouldChangeText(in: range, replacementString: nil) else { return }
        storage.beginEditing()
        change(storage)
        storage.endEditing()
        view.didChangeText()
    }

    private func updateActive() {
        let range = view.selectedRange(), storage = view.textStorage
        let font = range.length > 0 ? storage?.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont : view.typingAttributes[.font] as? NSFont
        var active: Set<Format> = []
        if let font {
            let traits = NSFontManager.shared.traits(of: font)
            if font.pointSize > 18 { active.insert(.title) } else if traits.contains(.boldFontMask) { active.insert(.bold) }
            if traits.contains(.italicFontMask) { active.insert(.italic) }
        }
        let line = (view.string as NSString).substring(with: paragraphs)
        for (format, marks) in Self.marks where marks.contains(where: line.hasPrefix) { active.insert(format) }
        if active != self.active { self.active = active }
    }

    // MARK: Pictures and copying

    func addPicture() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let file = panel.url, let data = try? Data(contentsOf: file) else { return }
        insert(picture: data)
    }

    func insert(picture data: Data) {
        guard view.isEditable, let small = Self.reduced(data) else { return }
        let wrapper = FileWrapper(regularFileWithContents: small.data)
        wrapper.preferredFilename = "Picture.\(small.ending)"
        let text = NSMutableAttributedString(attachment: NSTextAttachment(fileWrapper: wrapper))
        text.append(NSAttributedString(string: "\n"))
        text.addAttributes(NoteStyle.body, range: NSRange(location: 0, length: text.length))
        view.insertText(text, replacementRange: view.selectedRange())
    }

    /// A photo becomes a JPEG, a picture of the screen stays a PNG.
    static func reduced(_ data: Data) -> (data: Data, ending: String)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: longestSide,
            ] as CFDictionary) else { return nil }
        let isPhoto = CGImageSourceGetType(source).flatMap { UTType($0 as String) }.map { [UTType.jpeg, .heic, .heif].contains($0) } ?? false
        let picture = NSBitmapImageRep(cgImage: image)
        return picture.representation(using: isPhoto ? .jpeg : .png, properties: isPhoto ? [.compressionFactor: 0.82] : [:]).map { ($0, isPhoto ? "jpeg" : "png") }
    }

    /// Never wider than the text.
    private func fitPictures() {
        guard let storage = view.textStorage else { return }
        let width = max(120, (view.textContainer?.size.width ?? 600) - 12)
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard let attachment = value as? NSTextAttachment, let data = attachment.fileWrapper?.regularFileContents ?? attachment.contents, let image = NSImage(data: data),
                image.size.width > 0 else { return }
            let size = image.representations.first.map { NSSize(width: $0.pixelsWide / 2, height: $0.pixelsHigh / 2) } ?? image.size
            let scale = min(1, width / max(1, size.width))
            let bounds = NSRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
            guard attachment.bounds != bounds else { return }
            attachment.bounds = bounds
            view.layoutManager?.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
        }
    }

    /// Everything, formatted, without changing the selection the user sees.
    func copyAll() {
        guard let storage = view.textStorage, storage.length > 0 else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([storage.copy() as! NSAttributedString])
    }
}

/// Takes pictures from the clipboard and from other apps, and to-dos are ticked with a click.
final class NoteTextView: NSTextView {
    private var model: NoteEditorModel? { delegate as? NoteEditorModel }

    func find() {
        let item = NSMenuItem()
        item.tag = NSTextFinder.Action.showFindInterface.rawValue
        performTextFinderAction(item)
    }

    override func paste(_ sender: Any?) {
        let clipboard = NSPasteboard.general
        // Text that also has a picture of itself, as from a spreadsheet, is meant as text.
        if clipboard.string(forType: .string) == nil, let type = clipboard.availableType(from: [.png, .tiff, .init("public.jpeg")]), let data = clipboard.data(forType: type) {
            model?.insert(picture: data)
        } else if clipboard.string(forType: .string) != nil {
            // Foreign fonts and colours have no place here, and a white text would be invisible.
            pasteAsPlainText(sender)
        } else {
            super.paste(sender)
        }
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let files = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        let pictures = files.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }.compactMap { try? Data(contentsOf: $0) }
        guard !pictures.isEmpty else { return super.performDragOperation(sender) }
        setSelectedRange(NSRange(location: characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil)), length: 0))
        for picture in pictures { model?.insert(picture: picture) }
        return true
    }

    override func mouseDown(with event: NSEvent) {
        let index = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil)), text = string as NSString
        for place in [index, index - 1] where place >= 0 && place < text.length {
            let sign = text.substring(with: NSRange(location: place, length: 1))
            guard sign == "☐" || sign == "☑" else { continue }
            return tick(at: place)
        }
        super.mouseDown(with: event)
    }

    func tick(at place: Int) {
        let range = NSRange(location: place, length: 1), sign = (string as NSString).substring(with: range) == "☐" ? "☑" : "☐"
        guard isEditable, shouldChangeText(in: range, replacementString: sign) else { return }
        textStorage?.replaceCharacters(in: range, with: sign)
        didChangeText()
    }
}

struct NoteEditor: NSViewRepresentable {
    let model: NoteEditorModel

    func makeNSView(context: Context) -> NSScrollView { model.scroll }
    func updateNSView(_ view: NSScrollView, context: Context) {}
}
