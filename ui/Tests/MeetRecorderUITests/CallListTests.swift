import AppKit
import SwiftUI
import Testing
@testable import MeetRecorderUI

struct LastCallTests {
    let calendar = Calendar(identifier: .gregorian)
    let ended = Date(timeIntervalSince1970: 1_765_108_800)  // noon UTC
    let open = LastCall(id: "a")

    private func next(_ current: LastCall?, _ event: LastCall.Event) -> LastCall? {
        var utc = calendar
        utc.timeZone = .gmt
        return LastCall.next(current, on: event, calendar: utc)
    }

    @Test func aFinishedCallOpensInPlaceOfThePreviousOne() {
        #expect(next(nil, .callFinished("b")) == LastCall(id: "b"))
        #expect(next(open, .callFinished("b")) == LastCall(id: "b"))
    }

    @Test func aRecordingMinimizesTheLastCallAndKeepsItOnNow() {
        #expect(next(open, .recordingStarted) == LastCall(id: "a", isOpen: false))
        #expect(next(nil, .recordingStarted) == nil)
    }

    @Test func aRelaunchKeepsOnlyACallOfTheSameDay() {
        #expect(next(open, .launched(ended: ended, now: ended.addingTimeInterval(3600))) == open)
        #expect(next(open, .launched(ended: ended, now: ended.addingTimeInterval(13 * 3600))) == nil)
    }

    @Test func thePopoverMinimizesASettledCallAndLeavesAnUndecidedOneOpen() {
        let later = ended.addingTimeInterval(3600), tomorrow = ended.addingTimeInterval(86400)
        let minimized = LastCall(id: "a", isOpen: false)
        #expect(next(open, .popoverOpened(ended: ended, isSettled: false, now: tomorrow)) == open)
        #expect(next(open, .popoverOpened(ended: ended, isSettled: true, now: later)) == minimized)
        #expect(next(open, .popoverOpened(ended: ended, isSettled: true, now: tomorrow)) == nil)
        #expect(next(minimized, .popoverOpened(ended: ended, isSettled: false, now: later)) == minimized)
        #expect(next(minimized, .popoverOpened(ended: ended, isSettled: false, now: tomorrow)) == nil)
    }
}

struct CallAttentionTests {
    private func attention(
        _ video: VideoState = .notSaved, saveFailed: Bool = false, notes: NotesRunStatus = .none, interrupted: Bool = false,
        seen: Bool = false, unsentQuestion: Bool = false
    ) -> CallAttention? {
        .of(video: video, saveFailed: saveFailed, notes: notes, interrupted: interrupted, seen: seen, unsentQuestion: unsentQuestion)
    }

    @Test func movesAndVideoErrorsComeFirstAlsoWhenSeen() {
        #expect(attention(.moving(progress: 0.5), notes: .running, seen: true) == .movingVideo(0.5))
        #expect(attention(.moveFailed(.diskFull), notes: .done, seen: true) == .videoNotMoved)
        #expect(attention(.restoreFailed(.diskFull), seen: true) == .videoNotRestored)
        #expect(attention(.saved(MockURL.video), saveFailed: true, seen: true) == .videoNotMoved)
    }

    @Test func notesAndInterruptionsStayUntilTheyAreSeen() {
        #expect(attention(notes: .running, seen: true) == .notesRunning)
        #expect(attention(notes: .done, interrupted: true) == .notesReady)
        #expect(attention(notes: .failed) == .notesFailed)
        #expect(attention(interrupted: true) == .interrupted)
        #expect(attention(notes: .done, interrupted: true, seen: true) == nil)
        #expect(attention(interrupted: true, seen: true, unsentQuestion: true) == .questionNotSent)
        #expect(attention() == nil)
    }

    private enum MockURL { static let video = URL(fileURLWithPath: "/tmp/call.mp4") }
}

@MainActor
struct PopoverTabTests {
    @Test func withoutCallsThereIsOnlyNow() {
        let menu = MockData.menu(session: .idle, older: [])
        menu.tab = .recordings
        #expect(menu.visibleTab == .now)
        menu.calls = MockData.older()
        #expect(menu.visibleTab == .recordings)
    }

    @Test func aRecordingOrAnOpenQuestionLeavesTheLastCallMinimized() {
        let last = MockData.recap()
        let menu = MockData.menu(session: .idle, last: last)
        #expect(menu.openCall == last.id)
        menu.session = .asking(CallPrompt(id: "q", header: MockData.orbit))
        #expect(menu.openCall == nil)
        menu.session = .asking(CallPrompt(id: "q", header: MockData.orbit, declined: true))
        #expect(menu.openCall == last.id)
        for session in [SessionState.recording(MockData.recording()), .saving(MockData.orbit)] {
            menu.session = session
            #expect(menu.openCall == nil)
        }
    }

    @Test func theDotIsForOlderCallsThatWaitForTheUser() {
        let last = MockData.recap(interrupted: true)
        let menu = MockData.menu(session: .idle, last: last)
        #expect(last.attention == .interrupted && !menu.recordingsNeedLook)
        menu.calls[1].question = "Which racks go first?"
        #expect(menu.calls[1].attention == .questionNotSent && !menu.recordingsNeedLook)
        menu.calls[1].video = .moveFailed(.diskFull)
        #expect(menu.recordingsNeedLook)
    }

    @Test func aCallIsSettledOnceTheVideoIsDecidedAndItsNotesWereSeen() {
        let call = MockData.recap(video: .saved(MockData.savedVideo), notes: .started)
        call.notesRun = .done
        #expect(!call.isSettled)
        call.seen = true
        #expect(call.isSettled)
        call.video = .notSaved
        #expect(!call.isSettled)
        call.videoAvailable = false
        #expect(call.isSettled)
    }

    /// Laid out without a window: the content scrolls and the footer stays inside the height limit.
    @Test func thePopoverNeverGrowsPastItsHeight() async throws {
        let calls = (0..<30).map {
            MockData.call(MockData.longTitle, start: MockData.now.addingTimeInterval(Double(-$0) * 7200), minutes: 30)
        }
        let menu = MockData.menu(session: .idle, older: calls)
        let host = NSHostingController(rootView: PopoverView(model: menu, onAction: .ignore))
        host.sizingOptions = [.preferredContentSize]
        /// Waits for the layout, on a busy Mac too: the last height read when it never gets there.
        func height(in expected: ClosedRange<CGFloat>) async throws -> CGFloat {
            let deadline = Date().addingTimeInterval(10)
            repeat {
                host.view.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(20))
            } while !expected.contains(host.preferredContentSize.height) && Date() < deadline
            return host.preferredContentSize.height
        }
        #expect(try await (100...300).contains(height(in: 100...300)))
        menu.tab = .recordings
        #expect(try await height(in: 760...760) == 760)
        menu.tab = .now
        #expect(try await (100...300).contains(height(in: 100...300)))
    }
}
