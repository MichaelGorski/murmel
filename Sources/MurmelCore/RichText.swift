import Foundation

/// Text for the clipboard: formatted for Mail, Notes and Word, plain for everything else.
public struct RichText: Sendable, Equatable {
    public enum Block: Sendable, Equatable {
        case title(String), heading(String)
        /// `lead` is written bold in front, for example the name of a speaker.
        case paragraph(lead: String = "", String)
        case point(lead: String = "", String)
    }

    public var blocks: [Block]

    public init(_ blocks: [Block]) { self.blocks = blocks }
    public init(_ text: String) { blocks = [.paragraph(text)] }

    public var isEmpty: Bool { blocks.isEmpty }

    public var plain: String {
        var text = ""
        for (index, block) in blocks.enumerated() {
            if index > 0 {
                // Points of one list stand close together, everything else has an empty line in between.
                if case .point = block, case .point = blocks[index - 1] { text += "\n" } else { text += "\n\n" }
            }
            switch block {
            case .title(let line), .heading(let line): text += line
            case .paragraph(let lead, let line): text += lead.isEmpty ? line : "\(lead): \(line)"
            case .point(let lead, let line): text += "- " + (lead.isEmpty ? line : "\(lead): \(line)")
            }
        }
        return text
    }

    public var html: String {
        func escaped(_ text: String) -> String {
            text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;").replacing("\n", with: "<br>")
        }
        func line(_ lead: String, _ text: String) -> String { (lead.isEmpty ? "" : "<b>\(escaped(lead)):</b> ") + escaped(text) }
        var html = "<meta charset=\"utf-8\">", isInList = false
        for block in blocks {
            if case .point = block {
                if !isInList { html += "<ul>" }
                isInList = true
            } else if isInList {
                html += "</ul>"
                isInList = false
            }
            switch block {
            case .title(let text): html += "<h2>\(escaped(text))</h2>"
            case .heading(let text): html += "<h3>\(escaped(text))</h3>"
            case .paragraph(let lead, let text): html += "<p>\(line(lead, text))</p>"
            case .point(let lead, let text): html += "<li>\(line(lead, text))</li>"
            }
        }
        return html + (isInList ? "</ul>" : "")
    }
}

extension Summary {
    /// One list of the summary with its heading, in the order it is shown.
    public struct Section: Sendable, Equatable, Identifiable {
        public struct Item: Sendable, Equatable {
            /// Who does a task, with a question mark behind a name that is only guessed.
            public let person: String
            public let due: String
            public let point: Point

            public var block: RichText.Block { .point(lead: person, point.text + (due.isEmpty ? "" : " (\(due))")) }
        }
        public let id: Int
        public let title: String
        public let items: [Item]

        public var text: RichText { RichText([.heading(title)] + items.map(\.block)) }
    }

    public func sections(_ transcript: Transcript) -> [Section] {
        func items(_ points: [Point]) -> [Section.Item] { points.map { .init(person: "", due: "", point: $0) } }
        let tasks = tasks.map { Section.Item(person: transcript.marked($0.person), due: $0.due, point: $0.point) }
        let lists = [
            (isGerman ? "Entscheidungen" : "Decisions", items(decisions)), (isGerman ? "Aufgaben" : "Tasks", tasks),
            (isGerman ? "Offene Fragen" : "Open questions", items(questions)),
        ] + topics.map { ($0.title, items($0.points)) }
        return lists.enumerated().filter { !$1.1.isEmpty }.map { Section(id: $0, title: $1.0, items: $1.1) }
    }

    /// Everything, without the places in the conversation: those help only next to it.
    /// `title` is the one the user gave the meeting, if any.
    public func text(_ transcript: Transcript, title: String = "") -> RichText {
        RichText([.title(title.isEmpty ? self.title : title), .paragraph(overview)] + sections(transcript).flatMap(\.text.blocks))
    }
}

extension Transcript {
    /// Everything one speaker says until the next one starts becomes one paragraph.
    public var text: RichText {
        var parts: [(speaker: Int, text: String)] = []
        for turn in turns {
            if parts.last?.speaker == turn.speaker { parts[parts.count - 1].text += " " + turn.text }
            else { parts.append((turn.speaker, turn.text)) }
        }
        return RichText(parts.map { .paragraph(lead: label($0.speaker), $0.text) })
    }
}
