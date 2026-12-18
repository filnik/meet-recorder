import Foundation
import MeetRecorderNotes

/// Fake calls of the canvas: Orbit Daily in helios-product, and a 3 h workshop with 9 unnamed speakers.
enum Mocks {
    static let home = "/demo-home/recorder"
    static let folder = URL(fileURLWithPath: "\(home)/Movies/Meet/2026-12-07 0945 Orbit Daily")
    static let request = NotesRequest(
        questions: ["Abbiamo fissato la data del rilascio?"], projectRoot: "\(home)/Documents/projects/helios/helios-product",
        accountConfigDir: "\(home)/.claude-work", created: Date())

    static let calendar = Calendar.current
    static let now = calendar.date(bySettingHour: 10, minute: 52, second: 0, of: Date())!
    static let orbitStart = calendar.date(bySettingHour: 9, minute: 45, second: 0, of: now)!

    static func m(_ minutes: Double) -> Double { minutes * 60 }

    /// Speaker bands of the canvas (minutes), with the 12:20–13:04 exchange of the transcript in detail.
    static let orbitTurns: [NotesDocument.Turn] = {
        let coarse: [(String, Double, Double)] = [
            ("Speaker 1", 0, 2), ("Speaker 2", 2, 6), ("Speaker 3", 6, 8), ("Speaker 1", 8, 9), ("Speaker 2", 9, 12.333),
            ("Speaker 3", 12.333, 12.517), ("Speaker 1", 12.517, 12.683), ("Speaker 2", 12.683, 12.817),
            ("Speaker 4", 12.817, 12.917), ("Speaker 2", 12.917, 13.067), ("Speaker 1", 13.067, 15),
            ("Speaker 3", 15, 19), ("Speaker 4", 19, 21), ("Speaker 2", 21, 25), ("Speaker 3", 25, 27),
            ("Speaker 1", 27, 29), ("Speaker 2", 29, 32), ("Speaker 3", 32, 35), ("Speaker 4", 35, 39),
            ("Speaker 2", 39, 41), ("Speaker 1", 41, 42), ("Speaker 3", 42, 43), ("Speaker 4", 43, 45),
            ("Speaker 1", 45, 46),
        ]
        return coarse.map { NotesDocument.Turn(speaker: $0.0, startS: m($0.1), endS: m($0.2)) }
    }()

    static let orbit = NotesDocument(
        call: .init(title: "Orbit Daily", start: NotesJSON.iso(orbitStart), durationS: m(46)),
        answers: [
            .init(
                question: "Abbiamo fissato la data del rilascio?",
                answer: "Sì: il rilascio di Fern Lantern è fissato a giovedì 17 dicembre, se i test di martedì passano.",
                kind: .decision,
                quotes: [.init(text: "Diciamo giovedì 17, ma solo se martedì i test sono verdi.", atS: 761, speaker: "Speaker 2")])
        ],
        summary: [
            "Rivisto lo stato di Fern Lantern: il rilascio è fissato a giovedì 17 dicembre, se i test di martedì passano.",
            "La migrazione dei pagamenti slitta alla settimana del 21.",
            "Restano da chiarire il piano di rollback e chi segue il supporto il giorno del rilascio.",
        ],
        decisions: [
            .init(text: "Rilascio di Fern Lantern giovedì 17 dicembre, se i test di martedì passano", atS: 761, speaker: "Speaker 2"),
            .init(text: "La migrazione dei pagamenti passa alla settimana del 21", atS: 1085, speaker: "Speaker 1"),
            .init(text: "Un solo canale per il rilascio al posto dei thread sparsi", atS: 1650, speaker: "Speaker 1"),
        ],
        actions: [
            .init(text: "Preparare la checklist di rilascio", owner: "Speaker 1", atS: 784),
            .init(text: "Lanciare i test end-to-end martedì", owner: "Marta", atS: 775),
            .init(text: "Aggiornare la stima della migrazione", owner: "Luca", atS: 1120),
            .init(text: "Controllare i permessi del nuovo ambiente", owner: "Speaker 4", atS: 769),
            .init(text: "Scrivere il piano di rollback", owner: nil, atS: 1870),
        ],
        openQuestions: [
            .init(text: "Chi segue il supporto il giorno del rilascio?", atS: 2028),
            .init(text: "Il rollback richiede una finestra di manutenzione?", atS: 1890),
        ],
        speakers: [
            .init(label: "Speaker 1", name: nil, isMe: true, talkS: m(9), evidence: nil),
            .init(label: "Speaker 2", name: "Marta", isMe: false, talkS: m(17), evidence: "«Marta, tu cosa dici?» a 2:10"),
            .init(label: "Speaker 3", name: "Luca", isMe: false, talkS: m(12), evidence: "«grazie Luca» a 6:40"),
            .init(label: "Speaker 4", name: nil, isMe: false, talkS: m(8), evidence: nil),
        ],
        turns: orbitTurns,
        kbProposals: [
            .init(
                impact: .contradicts, target: "processo-di-rilascio.md",
                change: "dice «rilascio il lunedì», oggi si è deciso giovedì.", quoteAtS: 761)
        ],
        tickets: .init(create: 1, update: 0, comment: 0, items: [.init(op: .create, title: "Piano di rollback per Fern Lantern", taskId: nil)]),
        files: .init(
            minute: "meetings/meeting-2026-12-07-0945-orbit-daily.md",
            transcriptSrt: "media/2026-12-07-0945-orbit-daily/transcript.srt",
            transcriptTxt: "media/2026-12-07-0945-orbit-daily/transcript.txt",
            provenance: "media/2026-12-07-0945-orbit-daily/PROVENANCE.md", proposals: nil, tickets: nil),
        coverage: .init(ok: true, lostMinutes: [], note: nil), verify: .init(passed: 14, failed: 0), ambiguities: 0)

    static let orbitMeta = CallMeta(
        title: "Orbit Daily", meetCode: "abc-defg-hij", start: orbitStart, end: orbitStart.addingTimeInterval(m(46)),
        durationS: m(46), video: nil, videoState: .saved)

    static let orbitMarkers = [CallMarkers.Marker(tS: 750, note: "data rilascio"), .init(tS: 1865, note: nil)]

    static func keyframes(_ duration: Double) -> [Keyframe] {
        (0..<12).map { Keyframe(tS: (Double($0) + 0.5) * duration / 12, image: nil) }
    }

    static let cues: [TranscriptCue] = [
        .init(startS: 740, endS: 750, text: "Per i pagamenti non ce la facciamo questa settimana, mi servono almeno altri cinque giorni."),
        .init(startS: 751, endS: 760, text: "Ok, allora separiamo: il rilascio di Fern Lantern resta, la migrazione la spostiamo."),
        .init(startS: 761, endS: 768, text: "Diciamo giovedì 17, ma solo se martedì i test sono verdi."),
        .init(startS: 769, endS: 774, text: "Martedì mattina l'ambiente nuovo è pronto, i permessi li controllo io."),
        .init(startS: 775, endS: 783, text: "Allora i test end-to-end li lancio martedì dopo pranzo."),
        .init(startS: 784, endS: 790, text: "Perfetto. Giovedì 17 lo scrivo nella checklist di rilascio."),
    ]

    static let preparedTurns: [PreparedFile.Turn] = orbitTurns.map {
        PreparedFile.Turn(startS: $0.startS, endS: $0.endS, who: $0.speaker == "Speaker 1" ? .me : .others)
    }

    // MARK: - 3 h workshop, 9 speakers without names

    static let novaStart = calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 14))!
    static let novaDuration = 3 * 3600 + 2 * 60 + 15.0

    static let novaTurns: [NotesDocument.Turn] = {
        var turns: [NotesDocument.Turn] = []
        var t = 0.0
        var seed: UInt64 = 7
        while t < novaDuration {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let speaker = Int(seed >> 33) % 9 + 1
            let length = Double(Int(seed >> 40) % 420 + 90)
            turns.append(.init(speaker: "Speaker \(speaker)", startS: t, endS: min(novaDuration, t + length)))
            t += length
        }
        return turns
    }()

    static let nova = NotesDocument(
        status: .ok, call: .init(title: "Workshop trimestrale Nova", start: NotesJSON.iso(novaStart), durationS: novaDuration),
        answers: [],
        summary: [
            "Panoramica trimestrale di Nova: obiettivi del prossimo trimestre, stato dei gruppi e rischi aperti.",
            "Molte domande restano senza risposta.",
        ],
        decisions: [],
        actions: [
            .init(text: "Mandare le slide del trimestre", owner: "Speaker 3", atS: 2530),
            .init(text: "Fissare la prossima revisione", owner: nil, atS: 10290),
        ],
        openQuestions: [
            .init(text: "Chi decide le priorità del prossimo trimestre?", atS: 4360),
            .init(text: "Il budget per i nuovi strumenti è confermato?", atS: 7085),
            .init(text: "Si sposta la revisione di gennaio?", atS: 10152),
        ],
        speakers: [16, 15, 20, 28, 18, 16, 15, 18, 36].enumerated().map { index, minutes in
            .init(label: "Speaker \(index + 1)", name: nil, isMe: index == 0, talkS: m(Double(minutes)), evidence: nil)
        },
        turns: novaTurns, kbProposals: [], tickets: .init(create: 0, update: 0, comment: 0, items: []),
        files: .init(
            minute: "meetings/meeting-2026-12-04-1400-workshop-trimestrale-nova.md",
            transcriptSrt: "media/2026-12-04-1400-workshop-trimestrale-nova/transcript.srt",
            transcriptTxt: "media/2026-12-04-1400-workshop-trimestrale-nova/transcript.txt",
            provenance: "media/2026-12-04-1400-workshop-trimestrale-nova/PROVENANCE.md", proposals: nil, tickets: nil),
        coverage: .init(ok: true, lostMinutes: [], note: nil), verify: .init(passed: 9, failed: 0), ambiguities: 2)
}
