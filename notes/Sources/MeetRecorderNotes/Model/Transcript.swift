import Foundation

/// One cue of `transcript.srt`.
public struct TranscriptCue: Sendable, Equatable {
    public var startS: Double
    public var endS: Double
    public var text: String

    public init(startS: Double, endS: Double, text: String) {
        self.startS = startS
        self.endS = endS
        self.text = text
    }

    public static func parseSRT(_ srt: String) -> [TranscriptCue] {
        let normalized = srt.replacingOccurrences(of: "\r\n", with: "\n")
        return normalized.components(separatedBy: "\n\n").compactMap { block in
            let lines = block.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard let timeIndex = lines.firstIndex(where: { $0.contains("-->") }) else { return nil }
            let parts = lines[timeIndex].components(separatedBy: "-->")
            guard parts.count == 2, let start = seconds(parts[0]), let end = seconds(parts[1]) else { return nil }
            let text = lines[(timeIndex + 1)...].joined(separator: " ").trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? nil : TranscriptCue(startS: start, endS: end, text: text)
        }
    }

    /// `00:12:20,500` → 740.5.
    static func seconds(_ stamp: String) -> Double? {
        let fields = stamp.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
            .split(separator: ":")
        guard fields.count == 3, let h = Double(fields[0]), let m = Double(fields[1]), let s = Double(fields[2]) else {
            return nil
        }
        return h * 3600 + m * 60 + s
    }
}

/// A row of the Trascrizione view: consecutive cues of one speaker.
public struct TranscriptRow: Sendable, Equatable, Identifiable {
    public var id: Int
    public var startS: Double
    public var speaker: String?
    public var text: String

    public init(id: Int, startS: Double, speaker: String?, text: String) {
        self.id = id
        self.startS = startS
        self.speaker = speaker
        self.text = text
    }

    /// Gives each cue the speaker whose turn overlaps it most, then joins consecutive cues of the same speaker while
    /// the row stays under `maxSpan` seconds.
    public static func build(
        cues: [TranscriptCue], turns: [(speaker: String, startS: Double, endS: Double)], maxSpan: Double = 45
    ) -> [TranscriptRow] {
        var rows: [TranscriptRow] = []
        for cue in cues {
            let speaker = dominantSpeaker(cue, turns)
            if var last = rows.last, last.speaker == speaker, cue.endS - last.startS <= maxSpan {
                last.text += " " + cue.text
                rows[rows.count - 1] = last
            } else {
                rows.append(TranscriptRow(id: rows.count, startS: cue.startS, speaker: speaker, text: cue.text))
            }
        }
        return rows
    }

    static func dominantSpeaker(_ cue: TranscriptCue, _ turns: [(speaker: String, startS: Double, endS: Double)])
        -> String?
    {
        var overlap: [String: Double] = [:]
        for turn in turns where turn.endS > cue.startS && turn.startS < cue.endS {
            overlap[turn.speaker, default: 0] += min(turn.endS, cue.endS) - max(turn.startS, cue.startS)
        }
        return overlap.max { a, b in a.value == b.value ? a.key > b.key : a.value < b.value }?.key
    }
}
