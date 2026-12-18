import AppKit
import SwiftUI

public struct LoginItemToggle: View {
    private let model: LoginItemModel
    private let onFocus: (() -> Void)?
    @Environment(\.colorScheme) private var scheme

    public init(model: LoginItemModel, onFocus: (() -> Void)? = nil) {
        self.model = model
        self.onFocus = onFocus
    }

    public var body: some View {
        let p = Palette.of(scheme)
        VStack(alignment: .leading, spacing: 5) {
            Toggle("Apri all'avvio del Mac", isOn: Binding(get: { model.isOn }, set: { model.setEnabled($0) }))
                .toggleStyle(SmallSwitchStyle(onFocus: onFocus))
                .disabled(model.status == .unavailable)
            if model.status == .requiresApproval {
                Text("Consenti l'avvio di Meet Recorder in Impostazioni di Sistema.")
                    .font(.system(size: 11)).foregroundStyle(p.sec)
                Button("Apri Impostazioni di Sistema") { model.openApprovalSettings() }
                    .buttonStyle(TextButtonStyle(color: p.link))
            }
            if let error = model.errorMessage {
                Text(error).font(.system(size: 11)).foregroundStyle(p.sec)
            }
        }
        .onAppear { model.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refresh()
        }
    }
}
