import Foundation
import UserNotifications

/// Content and categories of the app's notifications. Scheduling and responses belong to the app.
public enum MeetNotifications {
    public static let recordingStartedCategory = "recording-started"
    public static let notesReadyCategory = "notes-ready"
    public static let callDetectedCategory = "call-detected"
    public static let stopAction = "stop"
    public static let stopAndDiscardAction = "stop-discard"
    public static let recordAction = "record"
    public static let dontRecordAction = "dont-record"
    /// `userInfo` key with the call folder path.
    public static let callFolderKey = "call_folder"
    /// `userInfo` key with the `CallPrompt.id` of a "Call rilevata" notification.
    public static let promptKey = "prompt_id"

    /// Register once with `UNUserNotificationCenter.current().setNotificationCategories(_:)`.
    public static func categories() -> Set<UNNotificationCategory> {
        let stop = UNNotificationAction(identifier: stopAction, title: L10n.text("stop"), options: [])
        let discard = UNNotificationAction(identifier: stopAndDiscardAction, title: L10n.text("stop_and_discard"), options: [.destructive])
        let record = UNNotificationAction(identifier: recordAction, title: L10n.text("record"), options: [])
        let dontRecord = UNNotificationAction(identifier: dontRecordAction, title: L10n.text("dont_record"), options: [])
        return [
            UNNotificationCategory(identifier: recordingStartedCategory, actions: [stop, discard], intentIdentifiers: []),
            UNNotificationCategory(identifier: notesReadyCategory, actions: [], intentIdentifiers: []),
            UNNotificationCategory(identifier: callDetectedCategory, actions: [record, dontRecord], intentIdentifiers: []),
        ]
    }

    /// "Call rilevata" / "Orbit Daily", with Registra and Non registrare.
    public static func callDetected(_ prompt: CallPrompt) -> UNMutableNotificationContent {
        let text = callDetectedText(prompt.header)
        let content = UNMutableNotificationContent()
        content.title = text.title
        content.body = text.body
        content.categoryIdentifier = callDetectedCategory
        content.userInfo = [promptKey: prompt.id]
        return content
    }

    public static func callDetectedText(_ header: CallHeader) -> (title: String, body: String) {
        (L10n.text("call_detected"), L10n.format("recording_starts_when_you_choose_record", header.displayName))
    }

    /// "Registrazione avviata" / "Orbit Daily · solo la finestra di Meet", with Ferma and Ferma e scarta.
    public static func recordingStarted(
        _ header: CallHeader, presentedScreen: Bool = false, callFolder: String
    ) -> UNMutableNotificationContent {
        let text = recordingStartedText(header, presentedScreen: presentedScreen)
        return content(text, category: recordingStartedCategory, callFolder: callFolder)
    }

    /// "Note pronte · Orbit Daily" / "3 decisioni · 5 azioni · 2 proposte".
    public static func notesReady(
        _ header: CallHeader, decisions: Int, actions: Int, proposals: Int, callFolder: String
    ) -> UNMutableNotificationContent {
        let text = notesReadyText(header, decisions: decisions, actions: actions, proposals: proposals)
        return content(text, category: notesReadyCategory, callFolder: callFolder)
    }

    public static func recordingStartedText(
        _ header: CallHeader, presentedScreen: Bool = false
    ) -> (title: String, body: String) {
        (L10n.text("recording_started"),
         presentedScreen ? header.displayName + " · " + L10n.text("meet_and_presented_screen")
            : L10n.format("meet_window_only", header.displayName))
    }

    public static func notesReadyText(
        _ header: CallHeader, decisions: Int, actions: Int, proposals: Int
    ) -> (title: String, body: String) {
        let parts = [
            count(decisions, "decision_count"),
            count(actions, "action_count"),
            count(proposals, "proposal_count"),
        ].compactMap { $0 }
        return (L10n.format("notes_ready", header.displayName), parts.isEmpty ? L10n.text("no_decisions_made") : parts.joined(separator: " · "))
    }

    private static func count(_ n: Int, _ key: String) -> String? {
        n <= 0 ? nil : L10n.format(key, n)
    }

    private static func content(
        _ text: (title: String, body: String), category: String, callFolder: String
    ) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = text.title
        content.body = text.body
        content.categoryIdentifier = category
        content.threadIdentifier = callFolder
        content.userInfo = [callFolderKey: callFolder]
        return content
    }
}
