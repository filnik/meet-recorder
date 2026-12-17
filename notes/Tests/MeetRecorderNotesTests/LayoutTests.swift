import AppKit
import SwiftUI
import Testing

@testable import MeetRecorderNotes

@MainActor
struct LayoutTests {
    private func size<V: View>(_ view: V, width: CGFloat) -> CGSize {
        NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: 10_000))
    }

    @Test func mostraLogStaysOnOneLineWhateverWidthItIsGiven() {
        let roomy = size(ShowLogLink {}, width: 400)
        let narrow = size(ShowLogLink {}, width: 30)
        #expect(narrow.height == roomy.height)
        #expect(narrow.width >= roomy.width)
    }

    @Test func theFailureCardKeepsItsButtonsAndTheLogLinkInsideThePopoverWidth() {
        let box = ErrorBox(message: NotesFailure.Kind.minuteFailedMessage, detail: nil, onShowLog: {}) {
            Button("Apri trascrizione") {}.buttonStyle(.bordered)
            Button("Riprova la minuta") {}.buttonStyle(.borderedProminent)
        }
        let popover = size(box, width: 300)
        let wide = size(box, width: 700)
        #expect(popover.width <= 300)
        // No room for one row: the link goes under the buttons, a whole line lower, instead of wrapping beside them.
        #expect(popover.height >= wide.height + size(ShowLogLink {}, width: 400).height)
    }

    private func doneBody(openNotes: (() -> Void)?) -> NotesRunBody {
        let actions = NotesRunActions(
            cancel: {}, retry: {}, retryMinute: {}, showLog: {}, openInITerm: {}, openTranscript: {}, openNotes: openNotes)
        return NotesRunBody(
            state: .done(NotesSummary(title: "Orbit Daily", decisions: 3, actions: 5, proposals: 1)),
            accountName: "claude", actions: actions, fixedNow: nil)
    }

    @Test func theDoneRowHasApriLeNoteAndTrascrizioneOnOneLineUnderTheStepsInsideThePopover() {
        let steps = size(doneBody(openNotes: nil), width: 330)
        let row = size(doneBody(openNotes: {}), width: 330)
        #expect(row.width <= 330)
        #expect(abs(row.height - (steps.height + 8 + 24)) < 0.5)
    }

    @Test func aRowTooNarrowForBothButtonsStacksThemAndCutsNoText() {
        let steps = size(doneBody(openNotes: nil), width: 170)
        let row = size(doneBody(openNotes: {}), width: 170)
        #expect(row.width <= 170)
        #expect(abs(row.height - (steps.height + 8 + 24 + 6 + 24)) < 0.5)
    }

    @Test func theWindowShowsNoDoneButtons() {
        let window = size(doneBody(openNotes: nil), width: 380)
        let steps = size(PhaseList(current: nil, failed: false), width: 380)
        #expect(abs(window.height - steps.height) < 0.5)
    }
}
