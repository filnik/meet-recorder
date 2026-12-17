import Foundation

/// How visible a recording is. `normal`: the recorder look (red dot and time in the menu bar, pill, confirmation,
/// notification). `discreet`: only a minus or a plus in the menu bar, nothing else on screen.
public enum RecordingMode: String, Codable, Sendable, CaseIterable {
    case normal
    case discreet
}

/// Where the mode of a recording came from, for the log.
public enum ModeSource: String, Sendable, Equatable {
    /// Settings › Modalità.
    case `default`
    /// "Ricorda per questa riunione".
    case remembered
    /// The eye in the question changed the preset.
    case toggled
}

public struct ModeChoice: Sendable, Equatable {
    public var mode: RecordingMode
    public var source: ModeSource

    public init(_ mode: RecordingMode, _ source: ModeSource) {
        self.mode = mode
        self.source = source
    }

    /// The remembered mode of the meeting, else the default.
    public static func resolve(title: MeetTitle, defaultMode: RecordingMode, memory: MeetingMemory) -> ModeChoice {
        if let remembered = memory.lookup(title) { return ModeChoice(remembered.mode, .remembered) }
        return ModeChoice(defaultMode, .default)
    }
}

/// A meeting whose mode is remembered. Keyed on the Meet code when the title had one, else on the normalised name.
public struct RememberedMeeting: Codable, Sendable, Equatable, Identifiable {
    public var name: String?
    public var code: String?
    public var mode: RecordingMode
    public var updated: Date

    public init(name: String?, code: String?, mode: RecordingMode, updated: Date) {
        self.name = name
        self.code = code
        self.mode = mode
        self.updated = updated
    }

    public var id: String {
        if let code { return "code:" + code }
        return "name:" + MeetingKey.normalise(name ?? "")
    }

    func matches(_ title: MeetTitle) -> Bool {
        if let code, let other = title.code { return code == other }
        guard let name, let other = title.name else { return false }
        return MeetingKey.normalise(name) == MeetingKey.normalise(other)
    }
}

/// What a meeting is remembered by: its Meet code, or its name when the window title has no code.
public struct MeetingKey: Sendable, Equatable {
    /// The code, or the name as the title shows it.
    public var label: String
    public var isCode: Bool

    /// Nil for a title with neither a name nor a code ("Meet"): such a call cannot be remembered.
    public init?(_ title: MeetTitle) {
        if let code = title.code {
            label = code
            isCode = true
        } else if let name = title.name, !Self.normalise(name).isEmpty {
            label = name
            isCode = false
        } else {
            return nil
        }
    }

    /// Case and accents folded, runs of spaces made one, trimmed.
    public static func normalise(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}

/// The remembered meetings, as JSON in the app's defaults. Unreadable data is an empty list.
public struct MeetingMemory: @unchecked Sendable {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Newest first.
    public var all: [RememberedMeeting] {
        guard let data = defaults.data(forKey: Settings.rememberedMeetingsKey) else { return [] }
        return (try? JSONDecoder().decode([RememberedMeeting].self, from: data)) ?? []
    }

    /// The entry with the title's code, else the one with its name.
    public func lookup(_ title: MeetTitle) -> RememberedMeeting? {
        let meetings = all
        if let code = title.code, let byCode = meetings.first(where: { $0.code == code }) { return byCode }
        return meetings.first { $0.matches(title) }
    }

    /// Remembers `mode` for the meeting, replacing any entry that matches it by code or by name.
    @discardableResult
    public func remember(_ title: MeetTitle, mode: RecordingMode, now: Date = Date()) -> RememberedMeeting? {
        guard MeetingKey(title) != nil else { return nil }
        let entry = RememberedMeeting(name: title.name, code: title.code, mode: mode, updated: now)
        write([entry] + all.filter { !$0.matches(title) && $0.id != entry.id })
        return entry
    }

    public func forget(_ title: MeetTitle) {
        write(all.filter { !$0.matches(title) })
    }

    public func forget(id: String) {
        write(all.filter { $0.id != id })
    }

    public func setMode(id: String, mode: RecordingMode, now: Date = Date()) {
        write(all.map { entry in
            guard entry.id == id else { return entry }
            var changed = entry
            changed.mode = mode
            changed.updated = now
            return changed
        })
    }

    /// A switch while the meeting is remembered with the mode it leaves: the remembered mode follows. Returns whether
    /// it wrote.
    @discardableResult
    public func follow(_ title: MeetTitle, from old: RecordingMode, to new: RecordingMode, now: Date = Date()) -> Bool {
        guard old != new, let entry = lookup(title), entry.mode == old else { return false }
        setMode(id: entry.id, mode: new, now: now)
        return true
    }

    private func write(_ meetings: [RememberedMeeting]) {
        guard let data = try? JSONEncoder().encode(meetings) else { return }
        defaults.set(data, forKey: Settings.rememberedMeetingsKey)
    }
}
