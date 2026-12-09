import Foundation

/// Deletes call folders 7 days after the call. Saved videos are never touched, wherever they are.
public struct Retention: Sendable {
    public struct Report: Sendable, Equatable {
        public var deleted: [String] = []
        /// Folders past their date kept because a saved video lives inside them.
        public var keptForSavedVideo: [String] = []
    }

    public let root: URL
    public let logDirectory: URL?
    public let days: Double

    public init(root: URL, logDirectory: URL? = nil, days: Double = Settings.retentionDays) {
        self.root = root
        self.logDirectory = logDirectory
        self.days = days
    }

    /// `active`: the folder being recorded, never deleted.
    @discardableResult
    public func sweep(now: Date, active: URL? = nil) -> Report {
        let fm = FileManager.default
        var report = Report()
        let entries = (try? fm.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])) ?? []
        let folders = entries.filter { url in
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            return values?.isDirectory == true && values?.isSymbolicLink != true
        }
        let metas = folders.map { url in (url, try? CallFolder(url: url).readMeta()) }
        let savedVideos = metas.compactMap { _, meta -> String? in
            guard let meta, meta.videoState == .saved, let video = meta.video else { return nil }
            return URL(fileURLWithPath: video).standardizedFileURL.path
        }

        for (url, meta) in metas {
            if let active, url.standardizedFileURL == active.standardizedFileURL { continue }
            // `meta.delete_after` is the date the UI shows; the start plus the current days only when meta is unreadable.
            if let meta {
                guard now >= meta.deleteAfter else { continue }
            } else {
                guard let start = Self.startFromName(url.lastPathComponent), now.timeIntervalSince(start) >= days * 86400 else { continue }
            }
            let prefix = url.standardizedFileURL.path + "/"
            if savedVideos.contains(where: { $0.hasPrefix(prefix) }) {
                report.keptForSavedVideo.append(url.lastPathComponent)
                continue
            }
            if (try? fm.removeItem(at: url)) != nil { report.deleted.append(url.lastPathComponent) }
        }

        let link = root.appendingPathComponent("latest")
        if let target = try? fm.destinationOfSymbolicLink(atPath: link.path),
            !fm.fileExists(atPath: root.appendingPathComponent(target).path)
        {
            try? fm.removeItem(at: link)
        }
        if let logDirectory { sweepLogs(logDirectory, now: now) }
        return report
    }

    /// "2026-12-07 0945 Title" → that local time, for folders whose `meta.json` is missing or unreadable.
    static func startFromName(_ name: String, calendar: Calendar = .current) -> Date? {
        guard let match = name.firstMatch(of: /^(\d{4})-(\d{2})-(\d{2}) (\d{2})(\d{2})/) else { return nil }
        var components = DateComponents()
        components.year = Int(match.output.1)
        components.month = Int(match.output.2)
        components.day = Int(match.output.3)
        components.hour = Int(match.output.4)
        components.minute = Int(match.output.5)
        return calendar.date(from: components)
    }

    private func sweepLogs(_ directory: URL, now: Date) {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "jsonl" {
            guard let day = Self.startFromName(file.deletingPathExtension().lastPathComponent + " 0000") else { continue }
            if now.timeIntervalSince(day) >= (days + 1) * 86400 { try? FileManager.default.removeItem(at: file) }
        }
    }
}
