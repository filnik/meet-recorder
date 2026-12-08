import AppKit
import UniformTypeIdentifiers

/// The folder the save panel opens in: the last one used, else the default from Settings.
public struct SaveFolderMemory {
    public static let key = "lastSaveFolder"
    let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func initialFolder(fallback: URL) -> URL {
        var isDirectory: ObjCBool = false
        if let path = defaults.string(forKey: Self.key),
           FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return fallback
    }

    public func remember(savedFile: URL) {
        defaults.set(savedFile.deletingLastPathComponent().path, forKey: Self.key)
    }
}

/// "Salva…": a free-standing save panel in the middle of the screen (not a sheet: the popover is closed by then).
@MainActor
public enum SaveVideoPanel {
    /// Returns the chosen destination of the MP4, or nil when cancelled.
    public static func run(
        defaultName: String, fallbackFolder: URL, memory: SaveFolderMemory = SaveFolderMemory()
    ) async -> URL? {
        let panel = NSSavePanel()
        panel.title = "Salva il video"
        panel.nameFieldLabel = "Salva come:"
        panel.prompt = "Salva"
        panel.nameFieldStringValue = defaultName
        panel.directoryURL = memory.initialFolder(fallback: fallbackFolder)
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        // A menu bar app is not active: bring the panel in front of the other apps.
        NSApp.activate()
        panel.center()
        let response = await withCheckedContinuation { continuation in
            panel.begin { continuation.resume(returning: $0) }
        }
        guard response == .OK, let url = panel.url else { return nil }
        memory.remember(savedFile: url)
        return url
    }
}
