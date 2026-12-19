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

    /// Called once a save succeeded: a folder whose move failed is not remembered.
    public func remember(savedFile: URL) {
        defaults.set(savedFile.deletingLastPathComponent().path, forKey: Self.key)
    }
}

/// "Salva…": a free-standing save panel (not a sheet), brought in front of the other apps and above the popover's own
/// window (its level is read, not guessed). The popover is held open meanwhile by the caller: a panel opened while it
/// was closing was cancelled on its own, and a menu bar app that is not active leaves the panel behind other windows.
@MainActor
public enum SaveVideoPanel {
    /// Returns the chosen destination of the MP4, or nil when cancelled.
    public static func run(
        defaultName: String, fallbackFolder: URL, memory: SaveFolderMemory = SaveFolderMemory(),
        above popover: NSWindow? = nil
    ) async -> URL? {
        let panel = NSSavePanel()
        panel.title = L10n.text("save_video")
        panel.nameFieldLabel = L10n.text("save_as")
        panel.prompt = L10n.text("save")
        panel.nameFieldStringValue = defaultName
        panel.directoryURL = memory.initialFolder(fallback: fallbackFolder)
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        let response = await withCheckedContinuation { continuation in
            panel.begin { continuation.resume(returning: $0) }
            PanelPlacement.bringToFront(panel, above: popover)
        }
        guard response == .OK, let url = panel.url else { return nil }
        return url
    }
}
