import CoreServices
import Foundation

/// Installing an update quits the app, which ends the recording in progress: the user confirms it first.
public enum UpdateRestart {
    /// The installer asks the app to quit with an Apple event. **Quit** in the popover sends none, and macOS adds its
    /// reason to the one it sends at log out, restart or shutdown: those quit as always, without a question.
    public static func needsConfirmation(updatePending: Bool, recording: Bool, quitEvent: NSAppleEventDescriptor?) -> Bool {
        guard updatePending, recording, let quitEvent,
            quitEvent.eventClass == AEEventClass(kCoreEventClass), quitEvent.eventID == AEEventID(kAEQuitApplication)
        else { return false }
        let reason = AEKeyword(kAEQuitReason)
        return quitEvent.attributeDescriptor(forKeyword: reason) == nil && quitEvent.paramDescriptor(forKeyword: reason) == nil
    }
}
