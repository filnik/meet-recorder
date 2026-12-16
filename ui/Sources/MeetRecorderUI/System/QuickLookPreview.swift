import AppKit
import Quartz

/// The Quick Look panel for a call's video, shown in front of the popover. The popover is held open by the caller
/// until `onClose` runs: a transient popover closes when another window takes the keyboard.
@MainActor
public final class QuickLookPreview: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    public static let shared = QuickLookPreview()

    private var item: URL?
    private var onClose: (() -> Void)?
    private var observer: NSObjectProtocol?

    /// Returns false when the system gives no panel: the caller opens the file in the default player instead.
    public func show(_ url: URL, above reference: NSWindow?, onClose: @escaping () -> Void) -> Bool {
        guard let panel = QLPreviewPanel.shared() else { return false }
        item = url
        self.onClose = onClose
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.currentPreviewItemIndex = 0
        PanelPlacement.bringToFront(panel, above: reference)
        if observer == nil {
            observer = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: panel, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.closed() } }
        }
        return true
    }

    private func closed() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        item = nil
        let done = onClose
        onClose = nil
        done?()
    }

    public nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { 1 }

    public nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated { item as NSURL? }
    }
}
