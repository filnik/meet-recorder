import SwiftUI

struct AutomaticUpdateChecksToggle: View {
    let settings: SettingsModel
    var onFocus: (() -> Void)? = nil
    let onAction: ActionSink
    @Environment(\.colorScheme) private var scheme

    var isOn: Binding<Bool> {
        Binding(
            get: { settings.automaticallyChecksForUpdates },
            set: { onAction(.setAutomaticUpdateChecks($0)) }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Toggle(L10n.text("check_for_updates_automatically"), isOn: isOn)
                .toggleStyle(SmallSwitchStyle(onFocus: onFocus))
            if !settings.hasUpdater {
                Text(L10n.text("update_checks_are_unavailable_in_local"))
                    .font(.system(size: 11)).foregroundStyle(Palette.of(scheme).sec)
            }
        }
    }
}
