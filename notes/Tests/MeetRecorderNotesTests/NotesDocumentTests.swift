import Foundation
import Testing

@testable import MeetRecorderNotes

struct NotesDocumentTests {
    @Test func sampleDecodesWithNullsAndEnums() throws {
        let notes = try NotesDocument.decode(Data(contentsOf: Fixture.url("notes-sample.json")))
        #expect(notes.status == .ok)
        #expect(notes.call.durationS == 2760)
        #expect(notes.answers[1].kind == .notSaid)
        #expect(notes.answers[0].quotes[0].atS == 761)
        #expect(notes.decisions[1].atS == nil)
        #expect(notes.actions[2].owner == nil)
        #expect(notes.speakers[0].isMe)
        #expect(notes.kbProposals.map(\.impact) == [.contradicts, .new])
        #expect(notes.tickets.items[1].taskId == "86c1x2y3z")
        #expect(notes.files.tickets == nil)
        #expect(notes.proposalCount == 4)
    }

    @Test func unknownKindFailsTheCheck() throws {
        var text = try String(contentsOf: Fixture.url("notes-sample.json"), encoding: .utf8)
        text = text.replacingOccurrences(of: #""kind": "not_said""#, with: #""kind": "maybe""#)
        #expect(throws: DecodingError.self) { try NotesDocument.decode(Data(text.utf8)) }
    }

    @Test func runRecordKeepsNullsAndRoundTrips() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("notes-run.json")
        let record = NotesRunRecord(
            sessionId: "s1", projectRoot: "/p", accountConfigDir: nil, started: Date(timeIntervalSince1970: 1_796_700_000),
            ended: nil, state: .running, error: nil, log: "/f/notes-run.log")
        try record.write(to: url)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        #expect(object["account_config_dir"] is NSNull)
        #expect(object["ended"] is NSNull)
        #expect(object["state"] as? String == "running")
        #expect(NotesRunRecord.read(url) == record)
    }

    @Test func srtCuesAreParsedAndJoinedBySpeaker() {
        let srt = """
            1
            00:12:20,000 --> 00:12:25,500
            Per i pagamenti non ce la facciamo

            2
            00:12:25,500 --> 00:12:30,000
            questa settimana.

            3
            00:12:31,000 --> 00:12:40,000
            Ok, allora separiamo.
            """
        let cues = TranscriptCue.parseSRT(srt)
        #expect(cues.count == 3)
        #expect(cues[1].startS == 745.5)
        let rows = TranscriptRow.build(
            cues: cues, turns: [("Speaker 3", 735, 750.5), ("Speaker 1", 750.5, 760)])
        #expect(rows.map(\.speaker) == ["Speaker 3", "Speaker 1"])
        #expect(rows[0].text == "Per i pagamenti non ce la facciamo questa settimana.")
        #expect(rows[1].startS == 751)
    }

    @Test func longMonologueIsSplitIntoRows() {
        let cues = (0..<6).map { TranscriptCue(startS: Double($0) * 10, endS: Double($0) * 10 + 10, text: "frase \($0)") }
        let rows = TranscriptRow.build(cues: cues, turns: [("Speaker 2", 0, 60)], maxSpan: 30)
        #expect(rows.map(\.startS) == [0, 30])
    }

    @Test func formatsFollowTheCanvas() {
        L10n.$bundle.withValue(L10n.resources(for: "it")) {
            #expect(NotesFormat.clock(761, callDuration: 2760) == "12:41")
            #expect(NotesFormat.clock(2530, callDuration: 10935) == "0:42:10")
            #expect(NotesFormat.duration(2760) == "46 min")
            #expect(NotesFormat.duration(10935) == "3:02:15")
            #expect(NotesFormat.talk(1020) == "17 min")
            #expect(NotesFormat.talk(20) == "1 min")
            #expect(NotesFormat.axisLabels(duration: 2760) == ["0:00", "10:00", "20:00", "30:00", "40:00", "46:00"])
            #expect(NotesFormat.axisLabels(duration: 10935) == ["0:00", "0:30", "1:00", "1:30", "2:00", "2:30", "3:02"])
        }
    }

    @Test func notificationCountsAgreeInNumber() {
        L10n.$bundle.withValue(L10n.resources(for: "it")) {
            #expect(NotesSummary(title: "Orbit Daily", decisions: 3, actions: 5, proposals: 2).notificationBody
                == "3 decisioni · 5 azioni · 2 proposte")
            #expect(NotesSummary(title: "Orbit Daily", decisions: 1, actions: 1, proposals: 0).notificationBody
                == "1 decisione · 1 azione · 0 proposte")
        }
    }

    @Test func copiedSummaryListsDecisionsActionsAndQuestions() throws {
        try L10n.$bundle.withValue(L10n.resources(for: "it")) {
            let notes = try NotesDocument.decode(Data(contentsOf: Fixture.url("notes-sample.json")))
            let text = notes.summaryText(
                title: "Orbit Daily", date: "Oggi 09:45–10:31",
                speakers: ["Speaker 1": SpeakerStyle(name: "Tu", color: .blue, talkS: 540)])
            #expect(text.hasPrefix("Orbit Daily · Oggi 09:45–10:31\n\nIn breve\n"))
            #expect(text.contains("1. Rilascio di Fern Lantern giovedì 17 dicembre, se i test di martedì passano [12:41]"))
            #expect(text.contains("2. Un solo canale per il rilascio al posto dei thread sparsi\n"))
            #expect(text.contains("- Tu: Preparare la checklist di rilascio [13:04]"))
            #expect(text.contains("- Senza responsabile: Scrivere il piano di rollback [31:10]"))
            #expect(text.hasSuffix("Domande aperte\n- Il rollback richiede una finestra di manutenzione? [31:30]"))
        }
    }

    @Test func keyframesAreSpreadOverTheCall() {
        let frames = (0..<40).map { FramesManifest.Frame(file: "frames/f\($0).jpg", tS: Double($0) * 60) }
        let picked = NotesWindowModel.pick(frames, count: 12, duration: 2400)
        #expect(picked.count == 12)
        #expect(picked.first?.tS == 120)
        #expect(picked.last?.tS == 2280)
        #expect(NotesWindowModel.pick(Array(frames.prefix(5)), count: 12, duration: 2400).count == 5)
    }
}
