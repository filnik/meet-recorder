import AppKit
import SwiftUI

public struct SetupView: View {
    @Bindable var model: SetupModel
    @Bindable var settings: SettingsModel
    let loginItem: LoginItemModel?
    let appIcon: NSImage?
    let onAction: ActionSink
    @Environment(\.colorScheme) private var scheme
    @Environment(\.renderOptions) private var render
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var bodySize = 13.0
    @ScaledMetric(relativeTo: .title2) private var titleSize = 17.0
    @AccessibilityFocusState private var headingFocused: Bool
    @State private var account: String?

    public init(model: SetupModel, settings: SettingsModel, loginItem: LoginItemModel? = nil,
                appIcon: NSImage? = nil, onAction: ActionSink) {
        self.model = model
        self.settings = settings
        self.loginItem = loginItem
        self.appIcon = appIcon
        self.onAction = onAction
    }

    private var p: Palette { Palette.of(scheme) }
    private var step: SetupStep { model.state.step }

    public var body: some View {
        VStack(spacing: 0) {
            if render.isStatic {
                layout(compact: typeSize.isAccessibilitySize)
                    .frame(width: 860, height: 548)
            } else {
                GeometryReader { geometry in
                    ScrollView {
                        layout(compact: geometry.size.width < 700 || typeSize.isAccessibilitySize)
                            .frame(minHeight: geometry.size.height, alignment: .top)
                    }
                    .id(step)
                }
            }
            Hairline(color: p.sep)
            footer
        }
        .font(.system(size: bodySize))
        .foregroundStyle(p.fg)
        .background(p.windowBg)
        .onChange(of: step) { headingFocused = true }
        .onChange(of: settings.projects) { onAction(.settingsChanged) }
        .onChange(of: settings.autoClose) { onAction(.settingsChanged) }
        .onChange(of: settings.recordingMode) { onAction(.settingsChanged) }
    }

    private func layout(compact: Bool) -> some View {
        let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 20))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 24))
        return layout {
            // VoiceOver reads the explanation and controls before the illustration.
            SetupIllustration(step: step, mode: settings.recordingMode, download: model.download)
                .frame(maxWidth: compact ? .infinity : 324)
                .frame(height: compact ? 190 : 508)
                .accessibilitySortPriority(0)
            VStack(alignment: .leading, spacing: 16) {
                if render.isStatic {
                    heading
                } else {
                    heading
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityLabel("Passo \(model.state.position) di \(model.state.steps.count). \(step.title)")
                        .accessibilityFocused($headingFocused)
                }
                content
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
            .accessibilityElement(children: .contain)
            .accessibilitySortPriority(1)
        }
        .padding(20)
    }

    private var heading: some View { Text(step.title).font(.system(size: titleSize, weight: .semibold)) }

    @ViewBuilder private var icon: some View {
        if let appIcon {
            Image(nsImage: appIcon).resizable().interpolation(.high).frame(width: 64, height: 64)
                .accessibilityHidden(true)
        } else {
            AppMark(size: 32, ringColor: p.fg, dotColor: .recRed).accessibilityHidden(true)
        }
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .welcome:
            icon
            Text("Registra le call di Google Meet in Chrome. Puoi anche preparare le note.")
        case .screen, .microphone, .notifications:
            if let kind = step.permission { permission(kind) }
        case .tools: tools
        case .model: download
        case .skill:
            Text("La skill call-notes prepara la minuta, controlla le citazioni e salva le note nel progetto.")
            skillLocations
        case .projects: projects
        case .preferences: preferences
        case .finish: finish
        }
    }

    @ViewBuilder private func permission(_ kind: PermissionKind) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if kind == .notifications { detail("Consigliate") }
            Text(kind.purpose)
            detail(kind.deniedText)
            if kind == .notifications {
                detail("La domanda per registrare compare comunque nel pannello e nel menu. In Normale puoi ricevere «Call rilevata» e «Registrazione avviata».")
            }
        }
        card {
            if model.requesting == kind {
                Label("In attesa di macOS…", systemImage: "hourglass")
            } else if kind == .screenRecording && model.state.restartRequired {
                Label("Esci e riapri Meet Recorder per continuare", systemImage: "arrow.clockwise")
                button("Esci e riapri", primary: true) { send(.relaunch) }
                if model.cannotRelaunch { detail("Riapri Meet Recorder dalla cartella Applicazioni.") }
            } else {
                switch model.permission(kind) {
                case .notDetermined:
                    Label("Avanti apre la richiesta di macOS.", systemImage: "info.circle")
                case .granted:
                    Label("Consentito", systemImage: "checkmark.circle").foregroundStyle(p.okText)
                case .denied:
                    Label("Negato", systemImage: "exclamationmark.circle").foregroundStyle(p.deniedText)
                    button("Apri Impostazioni di Sistema") { onAction(.openSystemSettings(kind)) }
                    if kind == .screenRecording {
                        detail("Vai in Privacy e Sicurezza → Registrazione schermo e audio di sistema. Se macOS chiede di riaprire l’app, conferma qui dopo aver attivato il permesso.")
                        button("Ho attivato il permesso") { send(.screenEnabled) }
                    }
                }
            }
        }
    }

    private var tools: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Trascrivi l’audio sul Mac con whisper.cpp. Claude usa la trascrizione e i materiali a cui accede per scrivere la minuta nel progetto scelto.")
            card {
                if Set(settings.accountChoices).count > 1 {
                    accountPicker(selection: $account)
                    Hairline(color: p.sep)
                }
                ForEach(SetupTool.allCases) { tool in
                    let check = tool == .account && model.tools[tool] != .checking
                        ? model.account(account) : model.tools[tool] ?? .checking
                    if tool != .claude { Hairline(color: p.sep) }
                    VStack(alignment: .leading, spacing: 4) {
                        ViewThatFits(in: .horizontal) {
                            HStack {
                                Text(tool.title).fontWeight(.semibold)
                                Spacer(minLength: 8)
                                status(check, account: tool == .account)
                            }
                            VStack(alignment: .leading) {
                                Text(tool.title).fontWeight(.semibold)
                                status(check, account: tool == .account)
                            }
                        }
                        if check != .ready && check != .checking {
                            switch tool {
                            case .claude: detail("Installa Claude Code dal Terminale.")
                            case .account: detail("Apri Claude nel Terminale e usa /login per verificare l’account.")
                            case .whisper: detail("Installa whisper.cpp per trascrivere l’audio sul Mac.")
                            case .python: detail("Serve Python 3.9 o successivo.")
                            }
                        }
                        if check != .checking {
                            button("Copia comando") { send(.copyCommand(tool, account: account)) }
                                .accessibilityLabel("Copia comando per \(tool.title)")
                        }
                    }
                }
            }
            button("Ricontrolla") { send(.recheck) }
                .disabled(model.tools.values.contains(.checking))
        }
    }

    private var download: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Il modello permette di trascrivere l’audio senza inviarlo a un servizio online.")
            detail("Circa 550 MB · Salva in ~/.cache/whisper.cpp/models/")
            card {
                switch model.download {
                case .missing:
                    button("Scarica modello", primary: true) { send(.download) }
                case .downloading(let name, let fraction):
                    Text("Scaricamento in corso…").fontWeight(.semibold)
                    Text(name).foregroundStyle(p.sec)
                    if let fraction {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                            GeometryReader { area in
                                Capsule().fill(p.track).overlay(alignment: .leading) {
                                    Capsule().fill(Color.accentBlue).frame(width: area.size.width * fraction)
                                }
                            }.frame(height: 5)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(name)
                        .accessibilityValue(Text(fraction, format: .percent.precision(.fractionLength(0))))
                    } else {
                        if render.isStatic {
                            Capsule().fill(p.track).frame(height: 4)
                        } else {
                            ProgressView().progressViewStyle(.linear).accessibilityLabel(name)
                        }
                    }
                    button("Annulla") { send(.cancelDownload) }
                case .ready(let vadUnavailable):
                    Label("Modello pronto", systemImage: "checkmark.circle").foregroundStyle(p.okText)
                    if vadUnavailable { detail("Il modello per rilevare la voce è assente. Puoi comunque trascrivere.") }
                case .offline, .failed:
                    Label(model.download == .offline ? "Connessione assente" : "Scaricamento non riuscito",
                          systemImage: "exclamationmark.circle").foregroundStyle(p.deniedText)
                    button("Riprova", primary: true) { send(.download) }
                }
            }
        }
    }

    private var skillLocations: some View {
        card {
            ForEach(model.skills) { location in
                VStack(alignment: .leading, spacing: 4) {
                    if location.check == .failed {
                        Text("Verifica la skill in").foregroundStyle(p.deniedText)
                    } else if location.check == .ready {
                        Label("Skill pronta", systemImage: "checkmark.circle").foregroundStyle(p.okText)
                    }
                    Text(Fmt.tildePath(location.path)).font(.system(.caption, design: .monospaced))
                        .help(location.path)
                }
            }
            if model.copyingSkill { Label("Copia in corso…", systemImage: "hourglass") }
            else {
                if model.skills.contains(where: { $0.check == .missing }) {
                    button("Copia la skill", primary: true) { send(.copySkill) }
                }
                if !model.skillsReady { button("Ricontrolla") { send(.recheck) } }
            }
        }
    }

    private var projects: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Il comando delle note parte nella cartella del progetto, con il suo account.")
            card {
                if settings.projects.isEmpty { detail("Nessun progetto configurato") }
                ForEach($settings.projects) { $project in
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                        GridRow {
                            Text("Nome")
                            InlineField(text: $project.name, fontSize: bodySize).accessibilityLabel("Nome del progetto")
                        }
                        GridRow {
                            Text("Cartella")
                            VStack(alignment: .leading, spacing: 5) {
                                Text(Fmt.tildePath(project.path)).font(.system(.caption, design: .monospaced))
                                    .help(project.path)
                                if model.unavailableProjects.contains(project.id) {
                                    Text("Cartella del progetto non trovata").foregroundStyle(p.deniedText)
                                }
                                button("Scegli") {
                                    ProjectFolderPicker.choose(start: project.path) { project.path = $0 }
                                }
                                .accessibilityLabel("Scegli la cartella di \(project.name)")
                            }
                        }
                        GridRow {
                            Text("Account")
                            VStack(alignment: .leading, spacing: 5) {
                                accountPicker(selection: $project.accountConfigDir)
                                let check = model.account(project.accountConfigDir)
                                status(check, account: true)
                                if check == .missing || check == .unverified {
                                    button("Copia comando") { send(.copyCommand(.account, account: project.accountConfigDir)) }
                                        .accessibilityLabel("Copia comando di accesso per \(Fmt.accountLabel(configDir: project.accountConfigDir))")
                                }
                            }
                        }
                    }
                    Hairline(color: p.sep)
                }
                button("Aggiungi progetto", symbol: "plus") {
                    ProjectFolderPicker.choose(start: "~/Documents/projects") { path in
                        settings.projects.append(ProjectSetting(
                            name: URL(fileURLWithPath: path).lastPathComponent, path: path, accountConfigDir: account))
                    }
                }
                if !settings.projects.isEmpty { button("Ricontrolla") { send(.recheck) } }
            }
            if !model.skillsReady && !settings.projects.isEmpty { skillLocations }
        }
    }

    @ViewBuilder private func accountPicker(selection: Binding<String?>) -> some View {
        if render.isStatic {
            Label(Fmt.accountLabel(configDir: selection.wrappedValue), systemImage: "chevron.up.chevron.down")
        } else {
            Picker("Account", selection: selection) {
                ForEach(settings.accountChoices, id: \.self) { dir in
                    Text(Fmt.accountLabel(configDir: dir)).tag(dir)
                }
            }
            .labelsHidden()
            .accessibilityLabel("Account")
        }
    }

    private var preferences: some View {
        card {
            Text("Modalità").fontWeight(.semibold)
            ModeSegments(selection: $settings.recordingMode)
            detail(settings.recordingMode.summary)
            Hairline(color: p.sep)
            Toggle(isOn: $settings.autoClose) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Chiudi da sola dopo 10 secondi")
                    detail(settings.autoClose
                           ? "Quando la call sembra finita, chiude se non rispondi"
                           : "Spenta: aspetta la tua risposta")
                }
            }
            .toggleStyle(SmallSwitchStyle())
            Hairline(color: p.sep)
            if let loginItem {
                LoginItemToggle(model: loginItem)
            } else if render.isStatic {
                Toggle("Apri all’avvio del Mac", isOn: .constant(false)).toggleStyle(SmallSwitchStyle())
            }
            Toggle("Controlla automaticamente gli aggiornamenti", isOn: Binding(
                get: { settings.automaticallyChecksForUpdates ?? false },
                set: { onAction(.setAutomaticUpdateChecks($0)) }
            ))
            .toggleStyle(SmallSwitchStyle())
            .disabled(settings.automaticallyChecksForUpdates == nil)
        }
    }

    private var finish: some View {
        VStack(alignment: .leading, spacing: 14) {
            icon
            Text("L’icona di Meet Recorder è in alto, nella barra dei menu del Mac.")
            Text(settings.recordingStart == .ask
                 ? "Entra in una call di Google Meet in Chrome. Quando compare «Call rilevata», premi «Registra» per iniziare."
                 : "Entra in una call di Google Meet in Chrome. Meet Recorder avvierà la registrazione dopo qualche secondo.")
            card {
                Label(model.state.includesNotes ? "Note configurate" : "Solo registrazione, le note dopo",
                      systemImage: model.state.includesNotes ? "checkmark.circle" : "record.circle")
                if model.state.includesNotes {
                    detail("Verifica l’accesso a Claude nel Terminale prima di preparare le note.")
                } else {
                    detail("Per preparare le note, apri Impostazioni e scegli «Riapri configurazione».")
                }
                if loginItem?.status == .requiresApproval, let loginItem {
                    Hairline(color: p.sep)
                    LoginItemToggle(model: loginItem)
                }
            }
        }
    }

    private var footer: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) { stepper; Spacer(minLength: 0); navigation }
            VStack(alignment: .trailing, spacing: 12) { stepper; navigation }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 20)
    }

    private var navigation: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { navigationButtons }
            VStack(alignment: .trailing, spacing: 8) { navigationButtons }
        }
    }

    @ViewBuilder private var navigationButtons: some View {
        if step.isNotesStep {
            button("Solo registrazione, le note dopo") { send(.skipNotes) }
        }
        if step != .welcome {
            button("Indietro") { send(.back) }.disabled(model.requesting != nil)
        }
        if !(step == .screen && model.state.restartRequired) {
            button(step == .finish ? "Fine" : "Avanti", primary: true) { send(.next) }
                .disabled(!canAdvance)
        }
    }

    private var canAdvance: Bool {
        if model.requesting != nil { return false }
        switch step {
        case .screen: return model.permission(.screenRecording) != .denied
        case .tools: return model.toolsReady
        case .model: return model.download.isReady
        case .skill: return model.skillsReady
        case .projects:
            return model.skillsReady && settings.projects.contains { !model.unavailableProjects.contains($0.id) }
        default: return true
        }
    }

    private var stepper: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Passo \(model.state.position) di \(model.state.steps.count) · \(step.shortTitle)")
                .font(.caption).fontWeight(.semibold)
            HStack(spacing: 4) {
                ForEach(Array(model.state.steps.enumerated()), id: \.element) { index, item in
                    Capsule().fill(item == step ? Color.accentBlue : index < model.state.position - 1 ? p.okText : p.track)
                        .frame(width: item == step ? 21 : 13, height: 4)
                        .help(item.title)
                }
            }
            .accessibilityHidden(true)
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(p.groupBg, in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(p.groupEdge, lineWidth: 0.5) }
    }

    private func detail(_ text: String) -> some View { Text(text).font(.caption).foregroundStyle(p.sec) }

    private func status(_ check: SetupCheck, account: Bool) -> some View {
        let title = switch check {
        case .checking: "Controllo in corso…"
        case .ready: "Pronto"
        case .missing: account ? "Accedi a Claude" : "Da installare"
        case .unverified: "Da verificare"
        case .failed: "Verifica non riuscita"
        }
        return Text(title).font(.caption).foregroundStyle(check == .ready ? p.okText : p.sec)
    }

    private func button(_ title: String, primary: Bool = false, symbol: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if let symbol { Label(title, systemImage: symbol) }
            else { Text(title) }
        }
        .buttonStyle(SetupButtonStyle(primary: primary, size: bodySize))
    }

    private func send(_ action: SetupAction) { onAction(.setup(action)) }
}

extension SetupStep {
    var title: String {
        if let permission { return permission.title }
        switch self {
        case .welcome: return "Configura Meet Recorder"
        case .tools: return "Prepara le note"
        case .model: return "Modello di trascrizione"
        case .skill: return "Skill call-notes"
        case .projects: return "Progetti"
        case .preferences: return "Come vuoi usare Meet Recorder?"
        case .finish: return "Tutto pronto"
        case .screen, .microphone, .notifications: return shortTitle
        }
    }

    var shortTitle: String {
        switch self {
        case .welcome: "Benvenuto"
        case .screen: "Schermo e audio"
        case .microphone: "Microfono"
        case .notifications: "Notifiche"
        case .tools: "Strumenti"
        case .model: "Modello"
        case .skill: "Skill"
        case .projects: "Progetti"
        case .preferences: "Preferenze"
        case .finish: "Fine"
        }
    }
}

private struct SetupButtonStyle: ButtonStyle {
    let primary: Bool
    let size: CGFloat
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        let p = Palette.of(scheme)
        configuration.label
            .font(.system(size: size, weight: primary ? .semibold : .regular))
            .padding(.horizontal, 14)
            .padding(.vertical, 5)
            .frame(minHeight: 26)
            .foregroundStyle(primary ? .white : p.fg)
            .background(primary ? Color.accentBlue : p.btnBg, in: .capsule)
            .overlay { if !primary { Capsule().strokeBorder(p.btnEdge, lineWidth: 0.5) } }
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}
