import AppKit
import Testing

@testable import MeetRecorderNotes

@MainActor
struct PlayerTests {
    private func playing() throws -> (NotesWindowModel, NotesWindowDelegate) {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("call-\(UUID().uuidString)")
        let model = NotesWindowModel(preview: folder, notes: nil, request: nil, meta: nil)
        model.play(at: 42)
        let player = try #require(model.player)
        #expect(player.rate > 0)
        return (model, NotesWindowDelegate(model: model))
    }

    @Test func closingTheWindowPausesTheVideoAndKeepsItWhereItWas() throws {
        let (model, delegate) = try playing()
        let player = try #require(model.player)
        delegate.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        #expect(player.rate == 0)
        #expect(player.timeControlStatus == .paused)
        #expect(model.player === player)
        #expect(model.playhead == 42)
    }

    @Test func sendingTheWindowToTheDockPausesTheVideo() throws {
        let (model, delegate) = try playing()
        delegate.windowWillMiniaturize(Notification(name: NSWindow.willMiniaturizeNotification))
        #expect(model.player?.rate == 0)
    }

    @Test func reopeningTheWindowOnEitherTabLeavesTheVideoPaused() throws {
        let (model, delegate) = try playing()
        delegate.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        for tab in [NotesWindowModel.Tab.transcript, .notes] {
            model.tab = tab
            model.reload()
            #expect(model.player?.rate == 0)
        }
    }
}
