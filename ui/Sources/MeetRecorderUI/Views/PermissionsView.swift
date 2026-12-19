import Foundation

extension PermissionKind {
    var title: String {
        switch self {
        case .screenRecording: L10n.text("screen_system_audio_recording")
        case .microphone: L10n.text("microphone")
        case .notifications: L10n.text("notifications")
        }
    }

    var purpose: String {
        switch self {
        case .screenRecording: L10n.text("records_the_meet_window_and_call")
        case .microphone: L10n.text("records_your_voice_on_the_you")
        case .notifications: L10n.text("tells_you_when_recording_starts")
        }
    }

    var symbol: String {
        switch self {
        case .screenRecording: "record.circle"
        case .microphone: "mic"
        case .notifications: "bell"
        }
    }

    /// What is lost while the permission is denied.
    var deniedText: String {
        switch self {
        case .screenRecording: L10n.text("meet_recorder_needs_screen_system_audio")
        case .microphone: L10n.text("allow_microphone_access_to_record_the")
        case .notifications: L10n.text("allow_notifications_to_get_an_alert")
        }
    }

    /// The System Settings pane of the permission.
    public var settingsURL: URL {
        let pane = switch self {
        case .screenRecording: "com.apple.preference.security?Privacy_ScreenCapture"
        case .microphone: "com.apple.preference.security?Privacy_Microphone"
        case .notifications: "com.apple.Notifications-Settings.extension"
        }
        return URL(string: "x-apple.systempreferences:\(pane)")!
    }
}
