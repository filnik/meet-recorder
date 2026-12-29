import CoreServices
import Foundation
import Testing
@testable import MeetRecorderIntegration

struct UpdateRestartTests {
    private func event(_ id: Int = Int(kAEQuitApplication)) -> NSAppleEventDescriptor {
        NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(id), targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    }

    @Test func installingAnUpdateDuringARecordingAsksFirst() {
        #expect(UpdateRestart.needsConfirmation(updatePending: true, recording: true, quitEvent: event()))
    }

    @Test func nothingIsAskedWithoutARecordingOrAnUpdate() {
        #expect(!UpdateRestart.needsConfirmation(updatePending: true, recording: false, quitEvent: event()))
        #expect(!UpdateRestart.needsConfirmation(updatePending: false, recording: true, quitEvent: event()))
    }

    @Test func quitInThePopoverAsksNothing() {
        #expect(!UpdateRestart.needsConfirmation(updatePending: true, recording: true, quitEvent: nil))
        #expect(!UpdateRestart.needsConfirmation(updatePending: true, recording: true, quitEvent: event(Int(kAEOpenApplication))))
    }

    @Test(arguments: [kAEQuitAll, kAEShutDown, kAERestart, kAEReallyLogOut])
    func logOutAndShutdownAreNeverHeldBack(reason: OSType) {
        let why = NSAppleEventDescriptor(typeCode: reason)
        let asParameter = event()
        asParameter.setParam(why, forKeyword: AEKeyword(kAEQuitReason))
        let asAttribute = event()
        asAttribute.setAttribute(why, forKeyword: AEKeyword(kAEQuitReason))
        #expect(!UpdateRestart.needsConfirmation(updatePending: true, recording: true, quitEvent: asParameter))
        #expect(!UpdateRestart.needsConfirmation(updatePending: true, recording: true, quitEvent: asAttribute))
    }
}
