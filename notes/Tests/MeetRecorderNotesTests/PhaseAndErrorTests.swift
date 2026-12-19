import Foundation
import Testing

@testable import MeetRecorderNotes

struct PhaseMappingTests {
    @Test func prepareLinesMoveThroughTranscribeAndSpeakers() throws {
        var tracker = PhaseTracker(.transcribe)
        var seen: [NotesPhase] = []
        for line in try Fixture.lines("prepare-progress.jsonl") {
            guard let progress = PrepareLine.parse(line) else { continue }
            if tracker.advance(to: PhaseMapper.phase(forPrepare: progress)) { seen.append(tracker.current) }
        }
        #expect(seen == [.speakers])
        #expect(tracker.current == .speakers)
    }

    @Test func prepareErrorLineIsRead() throws {
        let last = try #require(try Fixture.lines("prepare-error.jsonl").last.flatMap(PrepareLine.parse))
        #expect(last.error == "whisper-cli non trovato in PATH")
    }

    @Test func toolsMapToPhasesAndReadsSayNothing() {
        #expect(PhaseMapper.phase(for: ToolUse(name: "Read", filePath: "/x/prepared.json")) == nil)
        #expect(PhaseMapper.phase(for: ToolUse(name: "Write", filePath: "/p/meetings/m.md")) == .write)
        #expect(PhaseMapper.phase(for: ToolUse(name: "Bash", command: "codex exec --full-auto 'scrivi la minuta'")) == .write)
        #expect(PhaseMapper.phase(for: ToolUse(name: "Bash", command: "python3 prepare.py /f")) == .transcribe)
        #expect(PhaseMapper.phase(for: ToolUse(name: "Bash", command: "whisper-cli -m model.bin -f a.wav")) == .transcribe)
        #expect(PhaseMapper.phase(for: ToolUse(name: "Bash", command: "python3 verify_quotes.py --strict a b")) == .verify)
    }

    @Test func trackerOnlyMovesForward() {
        var tracker = PhaseTracker(.write)
        let moves = [tracker.advance(to: .transcribe), tracker.advance(to: nil), tracker.advance(to: .verify), tracker.advance(to: .write)]
        #expect(moves == [false, false, true, false])
        #expect(tracker.current == .verify)
    }

    @Test func realStreamReachesVerifyFromItsToolEvents() throws {
        var tracker = PhaseTracker(.write)
        for line in try Fixture.lines("two-results.jsonl") {
            for case .toolUse(let tool) in ClaudeStream.parse(line: line) {
                tracker.advance(to: PhaseMapper.phase(for: tool))
            }
        }
        #expect(tracker.current == .verify)
    }
}

struct ErrorClassificationTests {
    func classify(
        _ fixture: String? = nil, cancelled: Bool = false, binaryFound: Bool = true, exit: Int32 = 0,
        stderr: String = ""
    ) throws -> NotesFailure.Kind? {
        let summary = try fixture.map(Fixture.summary) ?? StreamSummary()
        return ErrorClassifier.classify(
            cancelled: cancelled, binaryFound: binaryFound, exitStatus: exit, summary: summary, stderr: stderr)
    }

    @Test func successfulRunIsNoError() throws {
        #expect(try classify("two-results.jsonl") == nil)
    }

    @Test func rejectedRateLimitIsTheUsageLimitWithItsReset() throws {
        #expect(try classify("rate-limit.jsonl", exit: 1) == .usageLimit(resetsAt: Date(timeIntervalSince1970: 1_796_738_400)))
    }

    @Test func notLoggedInIsClaudeNotFound() throws {
        #expect(try classify("not-logged-in.jsonl", exit: 1) == .claudeNotFound)
    }

    @Test func missingBinaryIsClaudeNotFound() throws {
        #expect(try classify(binaryFound: false, exit: 127) == .claudeNotFound)
    }

    @Test func cancelWinsOverEverythingElse() throws {
        #expect(try classify("rate-limit.jsonl", cancelled: true, exit: 143) == .interrupted)
    }

    @Test func crashWithoutResultIsAFailedMinute() throws {
        #expect(try classify(exit: 1, stderr: "TypeError: undefined") == .minuteFailed)
    }

    @Test func resultWithoutStructuredOutputIsAFailedMinute() throws {
        let line = #"{"type":"result","subtype":"error_max_turns","is_error":true,"session_id":"s"}"#
        var summary = StreamSummary()
        ClaudeStream.parse(line: line).forEach { summary.add($0) }
        let kind = ErrorClassifier.classify(cancelled: false, binaryFound: true, exitStatus: 0, summary: summary, stderr: "")
        #expect(kind == .minuteFailed)
    }

    @Test func legacyLimitTextCarriesItsEpoch() throws {
        let line = #"{"type":"result","is_error":true,"result":"Claude AI usage limit reached|1796738400"}"#
        var summary = StreamSummary()
        ClaudeStream.parse(line: line).forEach { summary.add($0) }
        let kind = ErrorClassifier.classify(cancelled: false, binaryFound: true, exitStatus: 1, summary: summary, stderr: "")
        #expect(kind == .usageLimit(resetsAt: Date(timeIntervalSince1970: 1_796_738_400)))
    }

    @Test func limitWordsInASuccessfulAnswerAreNotAnError() throws {
        var summary = try Fixture.summary("two-results.jsonl")
        summary.results[1].text = "Abbiamo parlato del rate limit reached ieri."
        #expect(ErrorClassifier.classify(cancelled: false, binaryFound: true, exitStatus: 0, summary: summary, stderr: "") == nil)
    }

    @Test func messagesFollowTheCanvas() {
        L10n.$bundle.withValue(L10n.resources(for: "it")) {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
            let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 10, minute: 39))!
            let today = calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 15))!
            let friday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 9, minute: 5))!
            #expect(NotesFormat.resetTime(today, now: now, calendar: calendar) == "alle 15:00")
            #expect(NotesFormat.resetTime(friday, now: now, calendar: calendar) == "ven 11 dic alle 09:05")

            let log = URL(fileURLWithPath: "/tmp/notes-run.log")
            let interrupted = NotesFailure(kind: .interrupted, phase: .write, transcriptReady: true, logURL: log)
            #expect(interrupted.message(accountName: "claude-work") == "Note interrotte durante «Scrivo la minuta». La trascrizione è salvata.")
            let early = NotesFailure(kind: .interrupted, phase: .transcribe, transcriptReady: false, logURL: log)
            #expect(early.message(accountName: "claude-work") == "Note interrotte durante «Trascrivo l’audio».")
            let notFound = NotesFailure(kind: .claudeNotFound, phase: .write, transcriptReady: true, logURL: log)
            #expect(notFound.detail(accountName: "claude-work")?.contains("claude-work non ha fatto l'accesso") == true)
            let unknownReset = NotesFailure(kind: .usageLimit(resetsAt: nil), phase: .write, transcriptReady: true, logURL: log)
            #expect(unknownReset.message(accountName: "claude") == "Limite di Claude raggiunto")
        }
    }
}
