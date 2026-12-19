import AppKit
import MeetRecorderNotes
import SwiftUI

/// Fictional Fablefen Works pilot, shared by the minutes and transcript documentation renders.
@MainActor
enum PilotDemo {
    static let title = "Foldfin pilot review"
    static let start = Mocks.calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 9, minute: 45))!
    static let duration = 1_100.0
    static let now = start.addingTimeInterval(duration + 60)
    static let folder = URL(fileURLWithPath: "\(Mocks.home)/Movies/Meet/2026-12-07 0945 \(title)")
    // Keep these questions in the same order as in the UI renderer's recap.
    static let pilotQuestion = "How many racks are in the pilot?"
    static let shippingQuestion = "What has to pass before shipping?"
    static let pilotQuote = TranscriptCue(
        startS: 260, endS: 265, text: "Let's build 24 racks, twelve for each seed library.")
    static let shippingQuote = TranscriptCue(
        startS: 552, endS: 558, text: "We ship only if the rack holds 4 kg for 48 hours without tipping.")
    static let request = NotesRequest(
        questions: [pilotQuestion, shippingQuestion], projectRoot: "\(Mocks.home)/Projects/foldfin-pilot",
        accountConfigDir: nil, created: start.addingTimeInterval(duration))

    static let cues: [TranscriptCue] = [
        .init(startS: 20, endS: 26, text: "Ada Quillfen has the load sheet. Milo Rookmere, can you cover both library pickups?"),
        pilotQuote,
        .init(startS: 322, endS: 328, text: "I'll keep the two batches separate so we can trace any returns."),
        shippingQuote,
        .init(startS: 562, endS: 568, text: "I'll finish the load test by Thursday and share the readings."),
        .init(startS: 735, endS: 741, text: "I'll confirm pickup dates with both libraries by Friday."),
        .init(startS: 940, endS: 946, text: "Do we include a spare mesh liner? Let's ask the libraries first."),
    ]

    static let turns: [NotesDocument.Turn] = [
        .init(speaker: "Speaker 1", startS: 0, endS: 90),
        .init(speaker: "Speaker 2", startS: 90, endS: 230),
        .init(speaker: "Speaker 3", startS: 240, endS: 318),
        .init(speaker: "Speaker 1", startS: 318, endS: 426),
        .init(speaker: "Speaker 2", startS: 426, endS: 580),
        .init(speaker: "Speaker 1", startS: 585, endS: 630),
        .init(speaker: "Speaker 3", startS: 630, endS: 781),
        .init(speaker: "Speaker 2", startS: 781, endS: 900),
        .init(speaker: "Speaker 1", startS: 920, endS: 1_000),
        .init(speaker: "Speaker 3", startS: 1_000, endS: 1_080),
    ]

    static let notes = NotesDocument(
        call: .init(title: title, start: NotesJSON.iso(start), durationS: duration),
        answers: [
            .init(
                question: pilotQuestion, answer: "24 Foldfin drying racks, split evenly between two seed libraries.",
                kind: .decision, quotes: [.init(text: pilotQuote.text, atS: pilotQuote.startS, speaker: "Speaker 3")]),
            .init(
                question: shippingQuestion, answer: "The rack must hold 4 kg for 48 hours without tipping.",
                kind: .decision, quotes: [.init(text: shippingQuote.text, atS: shippingQuote.startS, speaker: "Speaker 2")]),
        ],
        summary: [
            "Fablefen Works agreed on a two-library pilot for the Foldfin drying rack.",
            "A successful load test is required before dispatch.",
        ],
        decisions: [
            .init(text: "Build 24 racks for the pilot.", atS: pilotQuote.startS, speaker: "Speaker 3"),
            .init(text: "Hold dispatch until the load test passes.", atS: shippingQuote.startS, speaker: "Speaker 2"),
        ],
        actions: [
            .init(text: "Finish the 48-hour load test by Thursday.", owner: "Ada Quillfen", atS: 562),
            .init(text: "Confirm both library pickup dates by Friday.", owner: "Milo Rookmere", atS: 735),
        ],
        openQuestions: [.init(text: "Should each rack ship with a spare mesh liner?", atS: 940)],
        speakers: [
            speaker(1, name: "Iona Flintreed"),
            speaker(2, name: "Ada Quillfen"),
            speaker(3, name: "Milo Rookmere"),
        ],
        turns: turns, kbProposals: [], tickets: .init(create: 0, update: 0, comment: 0, items: []),
        files: .init(
            minute: "meetings/meeting-2026-12-07-0945-foldfin-pilot-review.md",
            transcriptSrt: "media/2026-12-07-0945-foldfin-pilot-review/transcript.srt",
            transcriptTxt: "media/2026-12-07-0945-foldfin-pilot-review/transcript.txt",
            provenance: "media/2026-12-07-0945-foldfin-pilot-review/PROVENANCE.md", proposals: nil, tickets: nil),
        coverage: .init(ok: true, lostMinutes: [], note: nil), verify: .init(passed: 2, failed: 0), ambiguities: 0)

    static func window(transcript: Bool = false) -> NotesWindowModel {
        let model = NotesWindowModel(
            preview: folder, notes: notes, request: request, meta: nil, keyframes: keyframes,
            markers: [.init(tS: 260, note: "Pilot quantities"), .init(tS: 552, note: "Load test")], cues: cues)
        model.runRecord = NotesRunRecord(
            sessionId: "67f3aade-f7cf-4e15-95ea-f53254cb734e", projectRoot: request.projectRoot,
            accountConfigDir: nil, started: start.addingTimeInterval(duration), ended: nil, state: .done,
            error: nil, log: folder.appendingPathComponent("notes-run.log").path)
        model.playhead = shippingQuote.startS
        if transcript {
            model.tab = .transcript
            model.search = "48 hours"
        }
        return model
    }

    private static func speaker(_ number: Int, name: String) -> NotesDocument.Speaker {
        let label = "Speaker \(number)"
        let talk = turns.filter { $0.speaker == label }.reduce(0) { $0 + $1.endS - $1.startS }
        return .init(label: label, name: name, isMe: number == 1, talkS: talk, evidence: number == 1 ? nil : "Named at 00:20")
    }

    private static let keyframes: [Keyframe] = [
        (15.0, "FOLDFIN", "Pilot review", "leaf", Color(red: 0.17, green: 0.35, blue: 0.30)),
        (260.0, "PILOT", "24 racks", "square.grid.2x2", Color(red: 0.20, green: 0.32, blue: 0.47)),
        (425.0, "TRAY", "Mesh liner", "square.grid.3x3", Color(red: 0.45, green: 0.29, blue: 0.20)),
        (552.0, "LOAD TEST", "4 kg · 48 h", "scalemass", Color(red: 0.32, green: 0.23, blue: 0.44)),
        (735.0, "PICKUP", "Two sites", "shippingbox", Color(red: 0.19, green: 0.37, blue: 0.42)),
        (940.0, "NEXT STEPS", "Spare liner?", "list.bullet.clipboard", Color(red: 0.33, green: 0.39, blue: 0.23)),
    ].map { time, label, title, symbol, color in
        let slide = PilotSlide(label: label, title: title, symbol: symbol, color: color)
        let renderer = ImageRenderer(content: slide)
        renderer.scale = 2
        let image = renderer.cgImage.map {
            NSImage(cgImage: $0, size: NSSize(width: 150, height: 54))
        }
        return Keyframe(tS: time, image: image)
    }
}

private struct PilotSlide: View {
    let label: String
    let title: String
    let symbol: String
    let color: Color

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(.system(size: 9, weight: .semibold)).opacity(0.8)
                Text(title).font(.system(size: 14, weight: .bold))
            }
            Spacer(minLength: 0)
            Image(systemName: symbol).font(.system(size: 25, weight: .light)).opacity(0.85)
        }
        .padding(12)
        .frame(width: 150, height: 54)
        .foregroundStyle(.white)
        .background(color)
    }
}
