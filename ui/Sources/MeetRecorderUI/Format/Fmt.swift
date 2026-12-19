import Foundation

/// Formatting of dates, times, sizes and counts for the UI.
public enum Fmt {
    public static var locale: Locale { L10n.locale }
    private static var italian: Bool { L10n.language == "it" }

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
        return L10n.format("minutes_short", Int((seconds / 60).rounded()))
    }

    /// `Oggi`, `Ieri`, otherwise `gio 3 dic`.
    public static func day(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return L10n.text("today") }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return L10n.text("yesterday")
        }
        return format(date, "EEE d MMM", calendar, template: italian ? nil : "EEE MMM d")
    }

    /// `Oggi 09:45–10:31 · 46 min`.
    public static func callSpan(start: Date, end: Date, now: Date, calendar: Calendar = .current) -> String {
        let span = "\(format(start, "HH:mm", calendar, template: italian ? nil : "jmm"))–\(format(end, "HH:mm", calendar, template: italian ? nil : "jmm"))"
        return "\(day(start, now: now, calendar: calendar)) \(span) · \(duration(end.timeIntervalSince(start)))"
    }

    /// `14 dic`.
    public static func shortDate(_ date: Date, calendar: Calendar = .current) -> String {
        format(date, "d MMM", calendar, template: italian ? nil : "MMM d")
    }

    /// `al 14 dic`, `all'8 dic`: the article elides before uno, otto, undici.
    public static func untilDay(_ date: Date, calendar: Calendar = .current) -> String {
        let dayNumber = calendar.component(.day, from: date)
        let key = [1, 8, 11].contains(dayNumber) ? "until_elision" : "until_date"
        return L10n.format(key, shortDate(date, calendar: calendar))
    }

    /// `alle 10:12`, `all'1:05`.
    public static func atTime(_ date: Date, calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: date)
        return L10n.format(hour == 1 ? "at_elision" : "at_time", format(date, "H:mm", calendar, template: italian ? nil : "jmm"))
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
        L10n.format(count == 1 ? "frame_one" : "frame_many", grouped(count))
    }

    /// `23 frame · 148 MB`.
    public static func recordingCounters(frames count: Int, bytes size: Int64) -> String {
        "\(frames(count)) · \(bytes(size))"
    }

    /// `Video 380 MB · Audio 42 MB · 87 frame`.
    public static func recapSizes(video: Int64, audio: Int64, frames count: Int) -> String {
        L10n.format("video_audio", bytes(video), bytes(audio), frames(count))
    }

    // MARK: Recap and recent texts

    /// `Non salvato: si cancella il 14 dic`, `… l'8 dic`: the row of a video not saved.
    public static func notSaved(until date: Date, calendar: Calendar = .current) -> String {
        let dayNumber = calendar.component(.day, from: date)
        let key = [1, 8, 11].contains(dayNumber) ? "date_elision" : "date_article"
        return L10n.format("video_unsaved", L10n.format(key, shortDate(date, calendar: calendar)))
    }

    public static func quarantineAfterError(until date: Date, calendar: Calendar = .current) -> String {
        L10n.format("the_video_stays_in_quarantine_until", untilDay(date, calendar: calendar))
    }

    public static func interrupted(at date: Date, calendar: Calendar = .current) -> String {
        L10n.format("recording_stopped_the_file_is_playable", atTime(date, calendar: calendar))
    }

    public static func moveFailure(_ failure: MoveFailure, home: String = NSHomeDirectory()) -> String {
        L10n.format("couldnt_move_the_video", reason(failure, home: home))
    }

    /// "Non salvare" could not bring the video back into the call folder.
    public static func restoreFailure(_ failure: MoveFailure, home: String = NSHomeDirectory()) -> String {
        L10n.format("couldnt_return_the_video_to_the", reason(failure, home: home))
    }

    private static func reason(_ failure: MoveFailure, home: String) -> String {
        switch failure {
        case .diskFull: L10n.text("the_disk_is_full")
        case .folderGone(let url): L10n.format("the_folder_no_longer_exists", tildePath(url.path, home: home))
        case .other(let message): message
        }
    }

    /// `si cancella tra 3 giorni`, counted in calendar days.
    public static func deletion(_ deleteAfter: Date, now: Date, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: deleteAfter)
        ).day ?? 0
        switch days {
        case ...0: return L10n.text("deletes_today")
        case 1: return L10n.text("deletes_tomorrow")
        default: return L10n.format("deletes_in_days", days)
        }
    }

    /// `gio 3 dic · si cancella tra 3 giorni`.
    public static func recentLine(start: Date, deleteAfter: Date, now: Date, calendar: Calendar = .current) -> String {
        "\(day(start, now: now, calendar: calendar)) · \(deletion(deleteAfter, now: now, calendar: calendar))"
    }

    public static func moving(_ progress: Double) -> String {
        L10n.format("moving_video", Int((min(max(progress, 0), 1) * 100).rounded()))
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
        guard italian else { return number.formatted(.number.locale(locale)) }
        var digits = String(number.magnitude)
        var groups: [Substring] = []
        while digits.count > 3 {
            groups.insert(digits.suffix(3), at: 0)
            digits.removeLast(3)
        }
        groups.insert(Substring(digits), at: 0)
        return (number < 0 ? "-" : "") + groups.joined(separator: ".")
    }

    private static func format(_ date: Date, _ pattern: String, _ calendar: Calendar, template: String? = nil) -> String {
        let formatter = DateFormatter()
        formatter.locale = pattern == "yyyy-MM-dd HHmm" ? Locale(identifier: "it_IT") : locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        if let template { formatter.setLocalizedDateFormatFromTemplate(template) }
        else { formatter.dateFormat = pattern }
        return formatter.string(from: date)
    }
}
