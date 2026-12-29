import Foundation

/// What the Meet window title says: the meeting's name and its code, when present.
/// Titles seen in Chrome look like "Meet - Weekly sync", "Meet – abc-defg-hij" or "Google Meet"; the spike's
/// `title_timeline` is where the real forms will show up.
public struct MeetTitle: Sendable, Equatable {
    public let raw: String
    public let name: String?
    public let code: String?

    public init(_ raw: String) {
        self.raw = raw
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in [" - Google Chrome", " – Google Chrome", " — Google Chrome"] {
            if let range = text.range(of: suffix) { text = String(text[..<range.lowerBound]) }
        }
        // Chrome adds it while the tab plays audio, so it comes and goes within a call.
        if text.hasSuffix(" 🔊") { text = String(text.dropLast(2)) }
        for prefix in ["Google Meet", "Meet"] {
            for separator in [" - ", " – ", " — ", ": "] where text.hasPrefix(prefix + separator) {
                text = String(text.dropFirst(prefix.count + separator.count))
            }
        }
        if text == "Google Meet" || text == "Meet" { text = "" }
        let code = raw.firstMatch(of: /\b([a-z]{3}-[a-z]{4}-[a-z]{3})\b/).map { String($0.output.1) }
        self.code = code
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        name = trimmed.isEmpty || trimmed == code ? nil : trimmed
    }
}
