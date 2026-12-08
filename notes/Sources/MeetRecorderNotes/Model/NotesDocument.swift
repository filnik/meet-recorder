import Foundation

/// `notes.json`: the `structured_output` of the call-notes run, in the shape of `notes.schema.json` (docs/contracts.md).
public struct NotesDocument: Codable, Sendable, Equatable {
    public enum Status: String, Codable, Sendable { case ok, partial }

    public struct Call: Codable, Sendable, Equatable {
        public var title: String?
        public var start: String
        public var durationS: Double

        public init(title: String?, start: String, durationS: Double) {
            self.title = title
            self.start = start
            self.durationS = durationS
        }
    }

    public struct Quote: Codable, Sendable, Equatable {
        public var text: String
        public var atS: Double
        public var speaker: String

        public init(text: String, atS: Double, speaker: String) {
            self.text = text
            self.atS = atS
            self.speaker = speaker
        }
    }

    public struct Answer: Codable, Sendable, Equatable {
        public enum Kind: String, Codable, Sendable {
            case decision, proposal, question, opinion, unclear
            case notSaid = "not_said"
        }

        public var question: String
        public var answer: String
        public var kind: Kind
        public var quotes: [Quote]

        public init(question: String, answer: String, kind: Kind, quotes: [Quote]) {
            self.question = question
            self.answer = answer
            self.kind = kind
            self.quotes = quotes
        }
    }

    public struct Decision: Codable, Sendable, Equatable {
        public var text: String
        public var atS: Double?
        public var speaker: String?

        public init(text: String, atS: Double?, speaker: String?) {
            self.text = text
            self.atS = atS
            self.speaker = speaker
        }
    }

    public struct Action: Codable, Sendable, Equatable {
        public var text: String
        public var owner: String?
        public var atS: Double?

        public init(text: String, owner: String?, atS: Double?) {
            self.text = text
            self.owner = owner
            self.atS = atS
        }
    }

    public struct OpenQuestion: Codable, Sendable, Equatable {
        public var text: String
        public var atS: Double?

        public init(text: String, atS: Double?) {
            self.text = text
            self.atS = atS
        }
    }

    public struct Speaker: Codable, Sendable, Equatable {
        public var label: String
        public var name: String?
        public var isMe: Bool
        public var talkS: Double
        public var evidence: String?

        public init(label: String, name: String?, isMe: Bool, talkS: Double, evidence: String?) {
            self.label = label
            self.name = name
            self.isMe = isMe
            self.talkS = talkS
            self.evidence = evidence
        }
    }

    public struct Turn: Codable, Sendable, Equatable {
        public var speaker: String
        public var startS: Double
        public var endS: Double

        public init(speaker: String, startS: Double, endS: Double) {
            self.speaker = speaker
            self.startS = startS
            self.endS = endS
        }
    }

    public struct KBProposal: Codable, Sendable, Equatable {
        public enum Impact: String, Codable, Sendable { case contradicts, new, enriches }

        public var impact: Impact
        public var target: String
        public var change: String
        public var quoteAtS: Double?

        public init(impact: Impact, target: String, change: String, quoteAtS: Double?) {
            self.impact = impact
            self.target = target
            self.change = change
            self.quoteAtS = quoteAtS
        }
    }

    public struct Tickets: Codable, Sendable, Equatable {
        public struct Item: Codable, Sendable, Equatable {
            public enum Op: String, Codable, Sendable { case create, update, comment }

            public var op: Op
            public var title: String
            public var taskId: String?

            public init(op: Op, title: String, taskId: String?) {
                self.op = op
                self.title = title
                self.taskId = taskId
            }
        }

        public var create: Int
        public var update: Int
        public var comment: Int
        public var items: [Item]

        public init(create: Int, update: Int, comment: Int, items: [Item]) {
            self.create = create
            self.update = update
            self.comment = comment
            self.items = items
        }

        public var total: Int { create + update + comment }
    }

    public struct Files: Codable, Sendable, Equatable {
        public var minute: String
        public var transcriptSrt: String
        public var transcriptTxt: String
        public var provenance: String
        public var proposals: String?
        public var tickets: String?

        public init(
            minute: String, transcriptSrt: String, transcriptTxt: String, provenance: String, proposals: String?,
            tickets: String?
        ) {
            self.minute = minute
            self.transcriptSrt = transcriptSrt
            self.transcriptTxt = transcriptTxt
            self.provenance = provenance
            self.proposals = proposals
            self.tickets = tickets
        }
    }

    public struct Coverage: Codable, Sendable, Equatable {
        public var ok: Bool
        public var lostMinutes: [Double]
        public var note: String?

        public init(ok: Bool, lostMinutes: [Double], note: String?) {
            self.ok = ok
            self.lostMinutes = lostMinutes
            self.note = note
        }
    }

    public struct Verify: Codable, Sendable, Equatable {
        public var passed: Int
        public var failed: Int

        public init(passed: Int, failed: Int) {
            self.passed = passed
            self.failed = failed
        }
    }

    public var version: Int
    public var status: Status
    public var call: Call
    public var answers: [Answer]
    public var summary: [String]
    public var decisions: [Decision]
    public var actions: [Action]
    public var openQuestions: [OpenQuestion]
    public var speakers: [Speaker]
    public var turns: [Turn]
    public var kbProposals: [KBProposal]
    public var tickets: Tickets
    public var files: Files
    public var coverage: Coverage
    public var verify: Verify
    public var ambiguities: Int

    public init(
        version: Int = 1, status: Status = .ok, call: Call, answers: [Answer], summary: [String], decisions: [Decision],
        actions: [Action], openQuestions: [OpenQuestion], speakers: [Speaker], turns: [Turn], kbProposals: [KBProposal],
        tickets: Tickets, files: Files, coverage: Coverage, verify: Verify, ambiguities: Int
    ) {
        self.version = version
        self.status = status
        self.call = call
        self.answers = answers
        self.summary = summary
        self.decisions = decisions
        self.actions = actions
        self.openQuestions = openQuestions
        self.speakers = speakers
        self.turns = turns
        self.kbProposals = kbProposals
        self.tickets = tickets
        self.files = files
        self.coverage = coverage
        self.verify = verify
        self.ambiguities = ambiguities
    }

    /// Knowledge-base proposals plus tickets: what "Continua in Claude" would ask about.
    public var proposalCount: Int { kbProposals.count + tickets.total }

    public static func decode(_ data: Data) throws -> NotesDocument {
        try NotesJSON.decoder.decode(NotesDocument.self, from: data)
    }
}

/// JSON conventions of the call folder: snake_case keys, local ISO 8601 dates with offset.
public enum NotesJSON {
    public static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = date(text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "not an ISO 8601 date: \(text)")
            }
            return date
        }
        return decoder
    }

    static let isoStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .current)
    static let isoStyleWhole = Date.ISO8601FormatStyle(timeZone: .current)

    public static func iso(_ date: Date) -> String { date.formatted(isoStyle) }

    public static func date(_ text: String) -> Date? {
        (try? isoStyle.parse(text)) ?? (try? isoStyleWhole.parse(text))
    }

    /// Writes a JSONSerialization object with sorted keys and unescaped slashes, atomically.
    static func write(_ object: Any, to url: URL) throws {
        let data = try JSONSerialization.data(
            withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: url, options: .atomic)
    }
}
