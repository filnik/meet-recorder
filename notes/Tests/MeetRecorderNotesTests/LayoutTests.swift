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
}
