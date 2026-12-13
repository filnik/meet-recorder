import SwiftUI

/// First launch: Screen Recording, Microphone and Notifications, then "Tutto pronto" or the denied state.
public struct PermissionsView: View {
    @Bindable var model: PermissionsModel
    let onAction: ActionSink
    @Environment(\.colorScheme) private var scheme

    public init(model: PermissionsModel, onAction: ActionSink) {
        self.model = model
        self.onAction = onAction
    }

    public var body: some View {
        let p = Palette.of(scheme)
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 12).fill(Color(hex: 0x1D1D1F))
                    .frame(width: 52, height: 52)
                    .overlay { AppMark(size: 32, ringColor: .white, dotColor: .recRed, dotRatio: 0.52, lineWidth: 2.3) }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Tre permessi, poi è pronta").font(.system(size: 17, weight: .semibold))
                    Text("Quando entri in una call di Meet ti chiede se registrarla: solo quella finestra, e si ferma quando esci.")
                        .foregroundStyle(p.ter)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(spacing: 0) {
                ForEach(PermissionKind.allCases, id: \.self) { kind in
                    row(kind, p)
                    if kind != PermissionKind.allCases.last { Hairline(color: p.sep).padding(.horizontal, 12) }
                }
            }
            .background(p.groupBg, in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(p.groupEdge, lineWidth: 0.5) }
            footer(p)
        }
        .font(.system(size: 13))
        .foregroundStyle(p.fg)
        .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 20)
        .frame(width: 520, alignment: .leading)
    }

    private func row(_ kind: PermissionKind, _ p: Palette) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 7).fill(p.track)
                .frame(width: 28, height: 28)
                .overlay {
                    Image(systemName: kind.symbol)
                        .symbolRenderingMode(kind == .screenRecording ? .palette : .monochrome)
                        .foregroundStyle(p.ter, Color.recRed)
                        .font(.system(size: 14))
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title)
                Text(kind.purpose).font(.system(size: 11)).foregroundStyle(p.sec)
            }
            Spacer(minLength: 0)
            switch model.status(kind) {
            case .notDetermined:
                Button("Consenti…") { onAction(.requestPermission(kind)) }.buttonStyle(CapsuleButtonStyle())
            case .granted:
                HStack(spacing: 6) { StatusIcon(kind: .ok); Text("Consentito") }
                    .font(.system(size: 12)).foregroundStyle(p.okText)
            case .denied:
                HStack(spacing: 6) { StatusIcon(kind: .denied); Text("Negato") }
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(p.errText)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
    }

    @ViewBuilder
    private func footer(_ p: Palette) -> some View {
        if let denied = model.firstDenied {
            HStack(spacing: 10) {
                Text(denied.deniedText)
                    .font(.system(size: 12)).foregroundStyle(p.deniedText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Apri Impostazioni di Sistema") { onAction(.openSystemSettings(denied)) }
                    .buttonStyle(CapsuleButtonStyle(primary: true))
                    .fixedSize()
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(p.deniedBg, in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(p.deniedEdge, lineWidth: 0.5) }
            laterButton
        } else if model.allGranted {
            HStack(spacing: 10) {
                Text("Tutto pronto: alla prossima call di Meet ti chiedo se registrarla.").font(.system(size: 12)).foregroundStyle(p.ter)
                Spacer(minLength: 0)
                Button("Fine") { onAction(.permissionsDone) }.buttonStyle(CapsuleButtonStyle(primary: true))
            }
        } else {
            laterButton
        }
    }

    private var laterButton: some View {
        HStack {
            Spacer()
            Button("Più tardi") { onAction(.permissionsLater) }.buttonStyle(CapsuleButtonStyle())
        }
    }
}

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
