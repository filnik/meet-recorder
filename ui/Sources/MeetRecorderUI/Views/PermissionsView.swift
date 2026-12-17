import Foundation

extension PermissionKind {
    var title: String {
        switch self {
        case .screenRecording: "Registrazione schermo e audio di sistema"
        case .microphone: "Microfono"
        case .notifications: "Notifiche"
        }
    }

    var purpose: String {
        switch self {
        case .screenRecording: "Per registrare solo la finestra di Meet e l'audio della call"
        case .microphone: "Per la tua voce, la traccia «Tu»"
        case .notifications: "Per dirti quando la registrazione parte"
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
        case .screenRecording: "Senza «Registrazione schermo e audio di sistema» Meet Recorder non può registrare le call."
        case .microphone: "Senza «Microfono» la traccia «Tu» resta vuota."
        case .notifications: "Senza «Notifiche» non ti avviso quando la registrazione parte."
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
