import AppKit
import SwiftUI

public struct LoginItemToggle: View {
    private let model: LoginItemModel
    private let selection: Bool?
    private let onFocus: (() -> Void)?
    private let onChange: (Bool) -> Void
    @Environment(\.colorScheme) private var scheme

    public init(model: LoginItemModel, selection: Bool? = nil, onFocus: (() -> Void)? = nil,
                onChange: @escaping (Bool) -> Void) {
        self.model = model
        self.selection = selection
        self.onFocus = onFocus
        self.onChange = onChange
    }

    public var body: some View {
        let p = Palette.of(scheme)
        VStack(alignment: .leading, spacing: 5) {
            Toggle("Apri all'avvio del Mac", isOn: Binding(get: { selection ?? model.isOn }, set: onChange))
                .toggleStyle(SmallSwitchStyle(onFocus: onFocus))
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
