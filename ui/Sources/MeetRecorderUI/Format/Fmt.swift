import Foundation

/// Every Italian text the UI computes from numbers and dates. Pure functions: calendar and clock come in.
public enum Fmt {
    public static let locale = Locale(identifier: "it_IT")

    // MARK: Time

    /// Running time: `0:42`, `12:48`, `2:58:13`.
    public static func elapsed(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let h = total / 3600, m = total % 3600 / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// Length of a finished call: `0:42` under a minute, `46 min`, `2:58:13` from an hour.
    public static func duration(_ seconds: TimeInterval) -> String {
        if seconds < 60 || seconds >= 3600 { return elapsed(seconds) }
        return "\(Int((seconds / 60).rounded())) min"
    }

    /// `Oggi`, `Ieri`, otherwise `gio 3 dic`.
    public static func day(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Oggi" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Ieri"
        }
        return format(date, "EEE d MMM", calendar)
    }

    /// `Oggi 09:45–10:31 · 46 min`.
    public static func callSpan(start: Date, end: Date, now: Date, calendar: Calendar = .current) -> String {
        let span = "\(format(start, "HH:mm", calendar))–\(format(end, "HH:mm", calendar))"
        return "\(day(start, now: now, calendar: calendar)) \(span) · \(duration(end.timeIntervalSince(start)))"
    }

    /// `14 dic`.
    public static func shortDate(_ date: Date, calendar: Calendar = .current) -> String {
        format(date, "d MMM", calendar)
    }

    /// `al 14 dic`, `all'8 dic`: the article elides before uno, otto, undici.
    public static func untilDay(_ date: Date, calendar: Calendar = .current) -> String {
        let dayNumber = calendar.component(.day, from: date)
        let article = [1, 8, 11].contains(dayNumber) ? "all'" : "al "
        return article + shortDate(date, calendar: calendar)
    }

    /// `alle 10:12`, `all'1:05`.
    public static func atTime(_ date: Date, calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: date)
        return (hour == 1 ? "all'" : "alle ") + format(date, "H:mm", calendar)
    }

    // MARK: Sizes and counts

    /// `3 MB`, `380 MB`, `1,4 GB`, `12 GB`. Decimal units, like the Finder.
    public static func bytes(_ count: Int64) -> String {
        let value = Double(max(0, count))
        if value >= 999_500_000 {
            let gb = value / 1_000_000_000
            if gb >= 9.95 { return grouped(Int(gb.rounded())) + " GB" }
            return gb.formatted(.number.precision(.fractionLength(1)).locale(locale)) + " GB"
        }
        return grouped(Int((value / 1_000_000).rounded())) + " MB"
    }

    /// `87 frame`, `1.024 frame`.
    public static func frames(_ count: Int) -> String {
        "\(grouped(count)) frame"
    }

    /// `23 frame · 148 MB`.
    public static func recordingCounters(frames count: Int, bytes size: Int64) -> String {
        "\(frames(count)) · \(bytes(size))"
    }

    /// `Video 380 MB · Audio 42 MB · 87 frame`.
    public static func recapSizes(video: Int64, audio: Int64, frames count: Int) -> String {
        "Video \(bytes(video)) · Audio \(bytes(audio)) · \(frames(count))"
    }

    // MARK: Recap and recent texts

    public static func quarantine(until date: Date, pending: Bool, calendar: Calendar = .current) -> String {
        let until = untilDay(date, calendar: calendar)
        return pending
            ? "Se non scegli, resta in quarantena fino \(until), poi si cancella"
            : "Resta in quarantena fino \(until), poi si cancella"
    }

    /// `Non salvato: si cancella il 14 dic`, `… l'8 dic`: the row after "Non salvare".
    public static func notSaved(until date: Date, calendar: Calendar = .current) -> String {
        let dayNumber = calendar.component(.day, from: date)
        let article = [1, 8, 11].contains(dayNumber) ? "l'" : "il "
        return "Non salvato: si cancella \(article)\(shortDate(date, calendar: calendar))"
    }

    public static func quarantineAfterError(until date: Date, calendar: Calendar = .current) -> String {
        "Il video resta in quarantena fino \(untilDay(date, calendar: calendar))."
    }

    public static func interrupted(at date: Date, calendar: Calendar = .current) -> String {
        "Registrazione interrotta \(atTime(date, calendar: calendar)) — il file è leggibile fino a lì"
    }

    public static func moveFailure(_ failure: MoveFailure, home: String = NSHomeDirectory()) -> String {
        "Non sono riuscito a spostare il video: \(reason(failure, home: home))."
    }

    /// "Non salvare" could not bring the video back into the call folder.
    public static func restoreFailure(_ failure: MoveFailure, home: String = NSHomeDirectory()) -> String {
        "Non sono riuscito a rimettere il video nella cartella della call: \(reason(failure, home: home))."
    }

    private static func reason(_ failure: MoveFailure, home: String) -> String {
        switch failure {
        case .diskFull: "il disco è pieno"
        case .folderGone(let url): "la cartella \(tildePath(url.path, home: home)) non esiste più"
        case .other(let message): message
        }
    }

    /// `si cancella tra 3 giorni`, counted in calendar days.
    public static func deletion(_ deleteAfter: Date, now: Date, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: deleteAfter)
        ).day ?? 0
        switch days {
        case ...0: return "si cancella oggi"
        case 1: return "si cancella domani"
        default: return "si cancella tra \(days) giorni"
        }
    }

    /// `gio 3 dic · si cancella tra 3 giorni`.
    public static func recentLine(start: Date, deleteAfter: Date, now: Date, calendar: Calendar = .current) -> String {
        "\(day(start, now: now, calendar: calendar)) · \(deletion(deleteAfter, now: now, calendar: calendar))"
    }

    public static func moving(_ progress: Double) -> String {
        "Sposto il video… \(Int((min(max(progress, 0), 1) * 100).rounded()))%"
    }

    // MARK: Names and paths

    /// `~/Documents/Call`.
    public static func tildePath(_ path: String, home: String = NSHomeDirectory()) -> String {
        guard !home.isEmpty, path == home || path.hasPrefix(home + "/") else { return path }
        return "~" + path.dropFirst(home.count)
    }

    /// The call folder name of docs/contracts.md: `2026-12-07 0945 Orbit Daily`, "/" and ":" become "-".
    public static func callName(start: Date, header: CallHeader, calendar: Calendar = .current) -> String {
        let name = header.displayName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        return "\(format(start, "yyyy-MM-dd HHmm", calendar)) \(name)"
    }

    /// Default name in the save panel: `2026-12-07 0945 Orbit Daily.mp4`.
    public static func videoFileName(start: Date, header: CallHeader, calendar: Calendar = .current) -> String {
        callName(start: start, header: header, calendar: calendar) + ".mp4"
    }

    /// `~/.claude-work` → `claude-work`; nil or `~/.claude` → `claude`.
    public static func accountLabel(configDir: String?) -> String {
        guard let dir = configDir?.trimmingCharacters(in: .whitespaces), !dir.isEmpty else { return "claude" }
        let last = (dir as NSString).lastPathComponent
        let trimmed = last.hasPrefix(".") ? String(last.dropFirst()) : last
        return trimmed.isEmpty ? "claude" : trimmed
    }

    /// One question per non-empty line.
    public static func questions(from text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    // MARK: Levels

    /// dBFS to a meter fraction: -60 dB and below is empty, 0 dB is full.
    public static func meterFraction(dB: Double) -> Double {
        guard dB.isFinite else { return 0 }
        return min(max((dB + 60) / 60, 0), 1)
    }

    // MARK: Helpers

    /// `1.024`: Italian groups thousands with a dot, also in four-digit numbers (ICU leaves those ungrouped).
    static func grouped(_ number: Int) -> String {
        var digits = String(number.magnitude)
        var groups: [Substring] = []
        while digits.count > 3 {
            groups.insert(digits.suffix(3), at: 0)
            digits.removeLast(3)
        }
        groups.insert(Substring(digits), at: 0)
        return (number < 0 ? "-" : "") + groups.joined(separator: ".")
    }

    private static func format(_ date: Date, _ pattern: String, _ calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}
