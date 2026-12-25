import Foundation

/// What a meeting was about. Every point names the turns it comes from.
public struct Summary: Codable, Sendable, Equatable {
    public struct Point: Codable, Sendable, Equatable {
        public var text: String
        public var turns: [Int]
        /// Numbers, days and months in the text that nobody said around those turns. Shown to the user as doubtful.
        public var doubtful: [String]?

        public init(text: String, turns: [Int], doubtful: [String]? = nil) {
            self.text = text
            self.turns = turns
            self.doubtful = doubtful
        }
    }
    public struct Task: Codable, Sendable, Equatable {
        public var person: String
        public var due: String
        public var point: Point

        public init(person: String, due: String, point: Point) {
            self.person = person
            self.due = due
            self.point = point
        }
    }
    public struct Topic: Codable, Sendable, Equatable {
        public var title: String
        public var points: [Point]

        public init(title: String, points: [Point]) {
            self.title = title
            self.points = points
        }
    }

    public var title: String
    public var overview: String
    public var decisions: [Point]
    public var tasks: [Task]
    public var questions: [Point]
    public var topics: [Topic]
    /// The same for the title and the overview, compared with the whole conversation.
    public var doubtful: [String]?

    public init(
        title: String, overview: String, decisions: [Point] = [], tasks: [Task] = [], questions: [Point] = [], topics: [Topic] = []
    ) {
        self.title = title
        self.overview = overview
        self.decisions = decisions
        self.tasks = tasks
        self.questions = questions
        self.topics = topics
    }

    /// Puts another name for a person, as a whole word.
    func replacing(_ old: String, with new: String) -> Summary {
        let pattern = "(?<![\\p{L}\\p{N}])\(NSRegularExpression.escapedPattern(for: old))(?![\\p{L}\\p{N}])"
        func change(_ text: String) -> String {
            text.replacingOccurrences(
                of: pattern, with: NSRegularExpression.escapedTemplate(for: new), options: .regularExpression)
        }
        func change(_ point: Point) -> Point { Point(text: change(point.text), turns: point.turns, doubtful: point.doubtful) }
        var result = Summary(
            title: change(title), overview: change(overview), decisions: decisions.map(change),
            tasks: tasks.map { Task(person: change($0.person), due: $0.due, point: change($0.point)) },
            questions: questions.map(change), topics: topics.map { Topic(title: change($0.title), points: $0.points.map(change)) })
        result.doubtful = doubtful
        return result
    }

    /// The headings follow the language of the summary.
    public var isGerman: Bool {
        let words = Set(WordErrors.words(overview))
        return !words.isDisjoint(with: ["und", "der", "die", "das", "ist", "wird", "wurde", "für", "mit"])
    }

    public func markdown(_ transcript: Transcript) -> String {
        func place(_ point: Point) -> String {
            let clocks = point.turns.compactMap { id in transcript.turns.first { $0.id == id }?.clock }
            return clocks.isEmpty ? "" : " [\(clocks.joined(separator: ", "))]"
        }
        func list(_ title: String, _ lines: [String]) -> String {
            lines.isEmpty ? "" : "\n## \(title)\n\n" + lines.map { "- \($0)\n" }.joined()
        }
        var text = "# \(title)\n\n\(overview)\n"
        if !transcript.unconfirmed.isEmpty {
            text += "\n\(isGerman ? "Noch nicht bestätigte Namen" : "Names not confirmed yet"): \(transcript.unconfirmed.joined(separator: ", "))\n"
        }
        text += list(isGerman ? "Entscheidungen" : "Decisions", decisions.map { $0.text + place($0) })
        text += list(isGerman ? "Aufgaben" : "Tasks", tasks.map { task in
            let who = task.person.isEmpty ? "" : "**\(transcript.marked(task.person)):** "
            return who + task.point.text + (task.due.isEmpty ? "" : " (\(task.due))") + place(task.point)
        })
        text += list(isGerman ? "Offene Fragen" : "Open questions", questions.map { $0.text + place($0) })
        for topic in topics { text += list(topic.title, topic.points.map { $0.text + place($0) }) }
        return text
    }
}
