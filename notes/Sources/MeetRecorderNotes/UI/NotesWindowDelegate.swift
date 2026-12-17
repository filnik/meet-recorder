import AppKit

/// The delegate of a "Documento" window: the window is kept when closed, so its video is paused when the window closes
/// or goes to the Dock, and stays paused when it comes back.
@MainActor
public final class NotesWindowDelegate: NSObject, NSWindowDelegate {
    private weak var model: NotesWindowModel?

    public init(model: NotesWindowModel) {
        self.model = model
    }

    public func windowWillClose(_ notification: Notification) {
        model?.pausePlayer()
    }

    public func windowWillMiniaturize(_ notification: Notification) {
        model?.pausePlayer()
    }
}
