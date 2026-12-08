import Foundation

/// Italian formats of the canvas: `12:41`, `0:42:10`, `46 min`, `3:02:15`, `Oggi 09:45–10:31`.
public enum NotesFormat {
    static let italian = Locale(identifier: "it_IT")

    /// A moment of the call: `m:ss`, or `h:mm:ss` for every moment of a call that lasts an hour or more.
    public static func clock(_ seconds: Double, callDuration: Double) -> String {
        let total = max(0, Int(seconds))
        let (h, m, s) = (total / 3600, total / 60 % 60, total % 60)
        if callDuration >= 3600 { return String(format: "%ld:%02ld:%02ld", h, m, s) }
        return String(format: "%ld:%02ld", total / 60, s)
    }

    /// The length of a call: `46 min`, or `3:02:15` from an hour up.
    public static func duration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total >= 3600 { return String(format: "%ld:%02ld:%02ld", total / 3600, total / 60 % 60, total % 60) }
        return "\(max(1, Int((Double(total) / 60).rounded()))) min"
    }

    /// Talk time of a speaker: `17 min`, `1 h 05 min`.
    public static func talk(_ seconds: Double) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        return minutes >= 60 ? String(format: "%ld h %02ld min", minutes / 60, minutes % 60) : "\(minutes) min"
    }

    /// `Oggi 09:45–10:31`, `Ieri 14:00–15:10`, `ven 4 dic 14:00–17:02`.
    public static func dayAndRange(start: Date, end: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = formatter("HH:mm", calendar)
        let day: String
        if calendar.isDate(start, inSameDayAs: now) {
            day = "Oggi"
        } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
            calendar.isDate(start, inSameDayAs: yesterday)
        {
            day = "Ieri"
        } else {
            day = formatter("EEE d MMM", calendar).string(from: start)
        }
        return "\(day) \(time.string(from: start))–\(time.string(from: end))"
    }

    /// "riprova alle 15:00", or with the day when the reset is not today.
    public static func resetTime(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = formatter("HH:mm", calendar).string(from: date)
        if calendar.isDate(date, inSameDayAs: now) { return "alle \(time)" }
        return "\(formatter("EEE d MMM", calendar).string(from: date)) alle \(time)"
    }

    static func formatter(_ format: String, _ calendar: Calendar) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = italian
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = format
        return formatter
    }

    /// Labels of the time axis: `0:00 10:00 … 46:00` or `0:00 0:30 … 3:02`, the last one the length of the call.
    public static func axisLabels(duration: Double) -> [String] {
        let minutes = duration / 60
        let steps: [Double] = [1, 2, 5, 10, 15, 30, 60, 120]
        let step = steps.first { minutes / $0 <= 6.5 } ?? 120
        func label(_ m: Double) -> String {
            let whole = Int(m)
            return duration >= 3600 ? String(format: "%ld:%02ld", whole / 60, whole % 60) : "\(whole):00"
        }
        var labels: [String] = []
        var m = 0.0
        while m < minutes - step * 0.35 {
            labels.append(label(m))
            m += step
        }
        labels.append(label(minutes))
        return labels
    }

    static func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
}
