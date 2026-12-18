import SwiftUI

struct AutomaticUpdateChecksToggle: View {
    let settings: SettingsModel
    var onFocus: (() -> Void)? = nil
    let onAction: ActionSink
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Toggle("Controlla automaticamente gli aggiornamenti", isOn: Binding(
                get: { settings.automaticallyChecksForUpdates },
                set: { onAction(.setAutomaticUpdateChecks($0)) }
            ))
            .toggleStyle(SmallSwitchStyle(onFocus: onFocus))
            if !settings.hasUpdater {
                Text("Le build locali non controllano gli aggiornamenti.")
                    .font(.system(size: 11)).foregroundStyle(Palette.of(scheme).sec)
            }
        }
    }
}
