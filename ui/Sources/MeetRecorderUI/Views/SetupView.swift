import AppKit
import SwiftUI

public struct SetupView: View {
    @Bindable var model: SetupModel
    @Bindable var settings: SettingsModel
    let loginItem: LoginItemModel?
    let onAction: ActionSink
    @Environment(\.colorScheme) private var scheme
    @Environment(\.renderOptions) private var render
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var scaledBodySize = 13.0
    @ScaledMetric(relativeTo: .caption) private var scaledDetailSize = 11.0
    @ScaledMetric(relativeTo: .title2) private var scaledTitleSize = 17.0
    @AccessibilityFocusState private var headingFocused: Bool
    @State private var selectedProject: UUID?

    private enum PreferenceRow: Hashable { case autoClose, login, updates }

    public static let minimumSize = CGSize(width: 520, height: 360)
    public static let idealSize = CGSize(width: 860, height: 600)

    public init(model: SetupModel, settings: SettingsModel, loginItem: LoginItemModel? = nil, onAction: ActionSink) {
        self.model = model
        self.settings = settings
        self.loginItem = loginItem
        self.onAction = onAction
    }

    private var accessibilityScale: CGFloat {
        switch typeSize {
        case .accessibility1: 1.18
        case .accessibility2: 1.30
        case .accessibility3: 1.42
        case .accessibility4: 1.62
        case .accessibility5: 1.85
        default: 1
        }
    }

    private var bodySize: CGFloat { max(scaledBodySize, 13 * accessibilityScale) }
    private var detailSize: CGFloat { max(scaledDetailSize, 11 * accessibilityScale) }
    private var titleSize: CGFloat { max(scaledTitleSize, 17 * accessibilityScale) }

    private var p: Palette { Palette.of(scheme) }
    private var step: SetupStep { model.state.step }
    private var currentProject: ProjectSetting? {
        settings.projects.first { $0.id == selectedProject } ?? settings.projects.first
    }
    private var checkingTools: Bool { model.tools.values.contains(.checking) }

    public var body: some View {
        VStack(spacing: 0) {
            GeometryReader { area in
                HStack(spacing: 20) {
                    if area.size.width >= 700 {
                        SetupIllustration(model: model, mode: settings.recordingMode, project: currentProject)
                            .frame(width: min(340, area.size.width * 0.4))
                            .accessibilitySortPriority(0)
                    }
                    VStack(spacing: 0) {
                        if render.isStatic {
                            // ImageRenderer cannot render an AppKit scroll view. Draw its top viewport.
                            GeometryReader { viewport in
                                details()
                                    .frame(width: viewport.size.width)
                                    .frame(height: viewport.size.height, alignment: .top)
                                    .clipped()
                            }
                        } else {
                            ScrollViewReader { proxy in
                                ScrollView { details(proxy) }
                                    .id(step)
                            }
                        }
                        if step.isNotesStep { notesActions.padding(.top, 4) }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilitySortPriority(1)
                }
                .padding([.horizontal, .top], 20)
                .padding(.bottom, 12)
            }
            Hairline(color: p.sep)
            footer
        }
        // A GeometryReader has no size of its own: without this the window shrinks to the footer.
        .frame(minWidth: Self.minimumSize.width, idealWidth: Self.idealSize.width,
               minHeight: Self.minimumSize.height, idealHeight: Self.idealSize.height)
        .font(.system(size: bodySize))
        .foregroundStyle(p.fg)
        .background(p.windowBg)
        .onChange(of: step) { headingFocused = true }
        .onChange(of: settings.projects) { onAction(.settingsChanged) }
        .onChange(of: settings.autoClose) { onAction(.settingsChanged) }
        .onChange(of: settings.recordingMode) { onAction(.settingsChanged) }
    }

    private func details(_ proxy: ScrollViewProxy? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if render.isStatic { heading }
            else {
                heading
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($headingFocused)
            }
            VStack(alignment: .leading, spacing: 16) { content(proxy) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 12)
    }

    private var heading: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let kind = step.permission {
                Image(systemName: kind.symbol).foregroundStyle(p.ter).accessibilityHidden(true)
            }
            Text(step.title)
            if step == .notifications && !typeSize.isAccessibilitySize {
                badge("Consigliate", color: p.tagText, background: p.tagBg)
            }
        }
        .font(.system(size: titleSize, weight: .semibold))
    }

    @ViewBuilder private func content(_ proxy: ScrollViewProxy?) -> some View {
        switch step {
        case .screen, .microphone, .notifications:
            if let kind = step.permission { permission(kind) }
        case .tools: tools
        case .projects: projects
        case .preferences: preferences(proxy)
        }
    }

    @ViewBuilder private func permission(_ kind: PermissionKind) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if kind == .notifications && typeSize.isAccessibilitySize {
                badge("Consigliate", color: p.tagText, background: p.tagBg)
            }
            if kind == .notifications {
                Text("In modalità Normale, le notifiche ti avvisano quando rilevo una call e quando parte la registrazione.")
                detail("Puoi rispondere alla domanda per registrare dal menu o dal pannello.")
            } else {
                Text(kind.purpose)
                if model.permission(kind) == .denied { detail(kind.deniedText) }
            }
        }
        .foregroundStyle(p.ter)

        card {
            VStack(alignment: .leading, spacing: 6) {
                if model.requesting == kind {
                    Label("In attesa di macOS…", systemImage: "hourglass")
                    if kind == .screenRecording {
                        button("Apri Impostazioni di Sistema") { onAction(.openSystemSettings(kind)) }
                    }
                } else if kind == .screenRecording && model.state.restartRequired {
                    Label("Riavvia Meet Recorder per attivare il permesso", systemImage: "arrow.clockwise")
                    detail("Dopo il riavvio, riprendi da Impostazioni… → Generali → Riapri configurazione.")
                    button("Esci e riapri", primary: true) { send(.relaunch) }
                    if model.cannotRelaunch { detail("Riapri Meet Recorder dalla cartella Applicazioni.") }
                } else {
                    switch model.permission(kind) {
                    case .notDetermined:
                        Text("Avanti apre la richiesta di macOS.")
                    case .granted:
                        Label("Consentito", systemImage: "checkmark.circle.fill").foregroundStyle(p.okText)
                    case .denied:
                        Label("Negato", systemImage: "exclamationmark.circle").foregroundStyle(p.deniedText)
                        detail(kind == .notifications ? "Impostazioni di Sistema → Notifiche" : "Privacy e sicurezza → \(kind.title)")
                        button("Apri Impostazioni di Sistema") { onAction(.openSystemSettings(kind)) }
                        if kind == .screenRecording {
                            detail("Se macOS chiede di riaprire l’app, conferma qui dopo aver attivato il permesso.")
                            button("Ho attivato il permesso") { send(.screenEnabled) }
                        }
                    }
                }
            }
            .padding(rowInsets)
        }
    }

    private var tools: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Trascrivi l’audio sul Mac con whisper.cpp. Claude Code o Codex usa la trascrizione e i materiali a cui accede per scrivere la minuta nel progetto scelto. Basta un motore con accesso verificato.")
                .foregroundStyle(p.ter)
            if model.toolsReady(in: settings), !ProjectNotesEngine.allCases.contains(where: model.engineReady) {
                detail("Puoi scegliere un altro account in «Progetti».")
            }
            download
            card {
                toolRow(.claude)
                separator
                toolRow(.account, engine: .claude)
                separator
                toolRow(.codex)
                separator
                toolRow(.codexAccount, engine: .codex)
                separator
                toolRow(.whisper)
                separator
                toolRow(.python)
            }
        }
    }

    private func toolRow(_ tool: SetupTool, engine: ProjectNotesEngine? = nil) -> some View {
        let check = model.tools[tool] ?? .checking
        let fallback = switch tool {
        case .claude: "~/.local/bin/claude"
        case .codex: "Versione 0.178.0 o successiva"
        case .whisper: "Trascrive l’audio sul Mac"
        case .python: "3.9 o successiva nel PATH"
        case .account, .codexAccount: "Account predefinito"
        }
        let path = model.toolDetails[tool].map { Fmt.tildePath($0) }
        return VStack(alignment: .leading, spacing: 5) {
            statusRow(tool.title, subtitle: path ?? fallback, mono: path != nil || tool == .claude) {
                if check != .checking { status(check, account: engine != nil) }
            }
            if check != .ready && check != .checking {
                if let engine {
                    let binary: SetupTool = engine == .codex ? .codex : .claude
                    if model.tools[binary] == .ready {
                        loginHelp(.init(engine: engine, directory: nil), check: check)
                    }
                } else {
                    detail(toolHelp(tool, check: check))
                    if let command = tool.installationCommand { copyCommand(tool, account: nil, command: command) }
                }
            }
        }
        .padding(rowInsets)
    }

    @ViewBuilder private func loginHelp(_ account: SetupAccount, check: SetupCheck) -> some View {
        let tool: SetupTool = account.engine == .codex ? .codexAccount : .account
        detail(toolHelp(tool, check: check))
        if let command = model.loginCommand(account.directory, engine: account.engine) {
            copyCommand(tool, account: account.directory, command: command)
            if tool == .account { detail("Poi, dentro Claude, scrivi /login.") }
        }
    }

    private func toolHelp(_ tool: SetupTool, check: SetupCheck) -> String {
        if check == .failed {
            return "La verifica non è riuscita. Controlla \(tool.title), poi premi «Ricontrolla»."
        }
        switch tool {
        case .claude: return "Installa Claude Code con l’installer ufficiale nel Terminale."
        case .account: return "Avvia Claude nel Terminale e accedi."
        case .codex: return "Installa o aggiorna Codex CLI con Homebrew."
        case .codexAccount: return "Accedi a Codex con il comando nel Terminale."
        case .whisper: return "Installalo con Homebrew, poi premi «Ricontrolla»."
        case .python: return "Installa con Homebrew una versione di Python 3 supportata."
        }
    }

    private func copyCommand(_ tool: SetupTool, account: String?, command: String) -> some View {
        let code = Text(command)
            .font(.system(size: detailSize, design: .monospaced))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
            .background(p.track, in: .rect(cornerRadius: 5))
            .textSelection(.enabled)
        let copy = button("Copia comando") { send(.copyCommand(tool, account: account)) }
            .accessibilityLabel("Copia comando per \(tool.title)")
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { code; copy }
            VStack(alignment: .leading, spacing: 6) { code; copy }
        }
    }

    private var notesActions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { skipLink; Spacer(minLength: 0); recheck }
            VStack(alignment: .leading, spacing: 6) { recheck; skipLink }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var skipLink: some View {
        Button("Solo registrazione, le note dopo") { send(.skipNotes) }
            .buttonStyle(TextButtonStyle(color: p.link))
    }

    @ViewBuilder private var recheck: some View {
        if step == .tools {
            if checkingTools { detail("Controllo in corso…") }
            button("Ricontrolla") { send(.recheck) }.disabled(checkingTools)
        } else if step == .projects && (!model.skillsReady || settings.projects.contains(where: { !model.projectReady($0) })) {
            if !settings.projects.isEmpty { button("Ricontrolla") { send(.recheck) }.disabled(checkingTools) }
        }
    }

    private var download: some View {
        card {
            VStack(alignment: .leading, spacing: 6) {
                if !model.download.isReady { Text("Modello di trascrizione").fontWeight(.medium) }
                switch model.download {
                case .missing:
                    detail("Avvio dello scaricamento · circa 550 MB")
                case .downloading(let progress):
                    if progress.name == SetupDownloadState.vadFile { detail("Rilevamento della voce") }
                    if let fraction = progress.fraction {
                        Bar(fraction: fraction, fill: .accentBlue, track: p.track, height: 5)
                    } else if render.isStatic {
                        Capsule().fill(p.track).frame(height: 5)
                    } else {
                        ProgressView().progressViewStyle(.linear).accessibilityLabel("Scaricamento in corso")
                    }
                    statusRow("Scaricamento in corso…", subtitle: transferDetail(progress)) {
                        button("Annulla") { send(.cancelDownload) }
                    }
                case .cancelling:
                    Label("Annullamento in corso…", systemImage: "hourglass")
                case .cancelled(let written):
                    Label("Scaricamento annullato", systemImage: "xmark.circle")
                    if written > 0 { detail("I \(bytes(written)) scaricati sono stati eliminati.") }
                    button("Riprova") { send(.download) }
                case .ready(let vadUnavailable), .cached(let vadUnavailable):
                    Label("Modello pronto", systemImage: "checkmark.circle.fill").foregroundStyle(p.okText)
                    if vadUnavailable { detail("La trascrizione funziona anche senza il modello di rilevamento della voce.") }
                case .offline, .failed:
                    Label(model.download == .offline ? "Connessione assente" : "Scaricamento non riuscito",
                          systemImage: "exclamationmark.circle").foregroundStyle(p.deniedText)
                    button("Riprova") { send(.download) }
                }
            }
            .padding(rowInsets)
        }
    }

    private func transferDetail(_ progress: SetupDownloadProgress) -> String {
        if let fraction = progress.fraction {
            return "\(fraction.formatted(.percent.precision(.fractionLength(0)))) · \(bytes(progress.written)) di \(bytes(progress.total))"
        }
        return progress.written > 0 ? "\(bytes(progress.written)) scaricati" : "Calcolo della dimensione…"
    }

    private func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .decimal)
    }

    private var skillLocations: some View {
        card {
            ForEach(model.skills) { location in
                VStack(alignment: .leading, spacing: 5) {
                    statusRow("Skill call-notes", subtitle: Fmt.tildePath(location.path), mono: true) {
                        if location.check == .ready {
                            Label("Skill pronta", systemImage: "checkmark.circle.fill").foregroundStyle(p.okText)
                        } else if location.check == .failed {
                            Label("Da verificare", systemImage: "exclamationmark.circle").foregroundStyle(p.deniedText)
                        } else if location.check == .missing && model.skills.count == 1 && !model.copyingSkill {
                            button("Copia la skill", primary: true) { send(.copySkill) }.disabled(checkingTools)
                        }
                    }
                    .help(location.path)
                    if location.check == .failed {
                        detail("Verifica la skill in \(Fmt.tildePath(location.path)). Meet Recorder conserva la copia esistente.")
                    } else if location.check == .ready && !model.copiedSkillPaths.contains(location.path) {
                        detail("C’è già una copia funzionante, o un link.")
                    }
                }
                .padding(rowInsets)
                if location.id != model.skills.last?.id { separator }
            }
            if model.copyingSkill {
                Label("Copia in corso…", systemImage: "hourglass").padding(rowInsets)
            } else if !model.skillsReady && !(model.skills.count == 1 && model.skills[0].check == .missing) {
                HStack(spacing: 8) {
                    if model.skills.contains(where: { $0.check == .missing }) {
                        button("Copia la skill", primary: true) { send(.copySkill) }.disabled(checkingTools)
                    }
                }
                .padding(rowInsets)
            }
        }
    }

    private var projects: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Il comando delle note parte nella cartella del progetto, con il suo motore e account.")
                .foregroundStyle(p.ter)
            card {
                if !typeSize.isAccessibilitySize {
                    projectColumns {
                        detail("Nome").bold()
                    } folder: {
                        detail("Cartella").bold()
                    } engine: {
                        detail("Motore e account").bold()
                    }
                    .padding(rowInsets)
                    separator
                }
                if settings.projects.isEmpty {
                    detail("Nessun progetto configurato").padding(rowInsets)
                }
                ForEach($settings.projects) { $project in
                    let name = InlineField(text: $project.name, fontSize: detailSize + 1)
                        .accessibilityLabel("Nome del progetto")
                        .help(project.name)
                    let folder = projectFolder($project)
                    let engine = projectAccount($project)
                    Group {
                        if typeSize.isAccessibilitySize {
                            VStack(alignment: .leading, spacing: 8) { name; folder; engine }
                        } else {
                            projectColumns { name } folder: { folder } engine: { engine }
                        }
                    }
                    .padding(rowInsets)
                    .background(selectedProject == project.id ? p.tagBg : .clear)
                    .contentShape(Rectangle())
                    .simultaneousGesture(TapGesture().onEnded { selectedProject = project.id })
                    .accessibilityAction(named: Text("Seleziona progetto")) { selectedProject = project.id }
                    separator
                }
                HStack(spacing: 8) {
                    button("Aggiungi progetto", symbol: "plus") {
                        ProjectFolderPicker.choose(start: "~/Documents/projects") { path in
                            let engine = model.preferredEngine
                            let directory = model.readyAccount(for: engine, in: settings)
                            let project = ProjectSetting(name: URL(fileURLWithPath: path).lastPathComponent,
                                                         path: path, accountConfigDir: directory, engine: engine)
                            selectedProject = settings.addProject(project)
                        }
                    }
                    Button {
                        settings.projects.removeAll { $0.id == selectedProject }
                        selectedProject = nil
                    } label: {
                        Image(systemName: "minus").frame(width: 26, height: 24)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Rimuovi progetto selezionato")
                    .disabled(selectedProject == nil)
                }
                .padding(rowInsets)
            }
            ForEach(model.projectAccountsNeedingAttention(settings.projects), id: \.self) { account in
                card {
                    VStack(alignment: .leading, spacing: 5) {
                        let name = account.engine.accountLabel(account.directory)
                        Text("\(account.engine.title) · \(name)").fontWeight(.medium)
                        let binary: SetupTool = account.engine == .codex ? .codex : .claude
                        if model.tools[binary] == .ready {
                            loginHelp(account, check: model.account(account.directory, engine: account.engine))
                        } else {
                            detail("Installa \(account.engine.title) in «Prepara le note».")
                        }
                    }
                    .padding(rowInsets)
                }
            }
            if !settings.projects.isEmpty {
                detail("Il nome viene dalla cartella e si può cambiare. Cambiando account, Meet Recorder ricontrolla l’accesso.")
                if !model.skillsReady && !model.skills.isEmpty && settings.projects.contains(where: model.projectReady) {
                    skillLocations
                }
            }
        }
    }

    private func projectColumns<Name: View, Folder: View, Engine: View>(
        @ViewBuilder name: () -> Name, @ViewBuilder folder: () -> Folder, @ViewBuilder engine: () -> Engine
    ) -> some View {
        HStack(alignment: .top, spacing: 10) {
            name().frame(width: 110, alignment: .leading)
            folder().frame(maxWidth: .infinity, alignment: .leading)
            engine().frame(width: 116, alignment: .leading)
        }
    }

    private func projectFolder(_ project: Binding<ProjectSetting>) -> some View {
        let path = project.wrappedValue.path
        return VStack(alignment: .leading, spacing: 5) {
            Button {
                ProjectFolderPicker.choose(start: path) { project.wrappedValue.path = $0 }
            } label: {
                Text(Fmt.tildePath(path)).font(.system(size: detailSize, design: .monospaced))
                    .multilineTextAlignment(.leading).lineLimit(2).truncationMode(.middle)
            }
            .buttonStyle(.plain)
            .help(path)
            .accessibilityLabel("Cartella: \(path)")
            if model.unavailableProjects.contains(project.wrappedValue.id) {
                detail("Cartella del progetto non trovata").foregroundStyle(p.deniedText)
                button("Scegli") { ProjectFolderPicker.choose(start: path) { project.wrappedValue.path = $0 } }
            }
        }
    }

    private func projectAccount(_ project: Binding<ProjectSetting>) -> some View {
        let engine = project.wrappedValue.engine
        return VStack(alignment: .leading, spacing: 4) {
            if render.isStatic {
                detail(engine.title)
            } else {
                Picker("Motore", selection: Binding(
                    get: { project.wrappedValue.engine },
                    set: { engine in
                        project.wrappedValue.engine = engine
                        project.wrappedValue.accountConfigDir = model.readyAccount(for: engine, in: settings)
                    }
                )) {
                    ForEach(ProjectNotesEngine.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .controlSize(.small)
            }
            accountPicker(selection: project.accountConfigDir, engine: engine)
            status(model.account(project.wrappedValue.accountConfigDir, engine: engine), account: true)
        }
    }

    @ViewBuilder private func accountPicker(selection: Binding<String?>, engine: ProjectNotesEngine) -> some View {
        let label = engine.accountLabel(selection.wrappedValue)
        if render.isStatic {
            Label(label, systemImage: "chevron.up.chevron.down")
                .font(.system(size: detailSize, design: .monospaced)).lineLimit(1).truncationMode(.middle)
        } else {
            Picker("Account", selection: selection) {
                ForEach(settings.choices(for: engine), id: \.self) { dir in
                    Text(engine.accountLabel(dir)).tag(dir)
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .help(selection.wrappedValue ?? label)
        }
    }

    private func preferences(_ proxy: ScrollViewProxy?) -> some View {
        let modeLabel = VStack(alignment: .leading, spacing: 2) {
            Text("Modalità")
            detail(settings.recordingMode.summary)
        }
        return VStack(alignment: .leading, spacing: 16) {
            card {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 12) { modeLabel; Spacer(minLength: 0); ModeSegments(selection: $settings.recordingMode) }
                    VStack(alignment: .leading, spacing: 8) { modeLabel; ModeSegments(selection: $settings.recordingMode) }
                }
                .padding(rowInsets)
            }
            card {
                Toggle(isOn: $settings.autoClose) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Chiudi da sola dopo 10 secondi")
                        detail(settings.autoClose ? "Quando la call sembra finita, chiude se non rispondi" : "Spenta: aspetta la tua risposta")
                    }
                }
                .toggleStyle(SmallSwitchStyle(onFocus: { proxy?.scrollTo(PreferenceRow.autoClose) }))
                .padding(rowInsets)
                .id(PreferenceRow.autoClose)

                if let loginItem {
                    separator
                    LoginItemToggle(model: loginItem, selection: model.state.loginItemChoice,
                                    onFocus: { proxy?.scrollTo(PreferenceRow.login) }) { enabled in
                        if model.state.loginItemChoice != nil { send(.setLoginItemChoice(enabled)) }
                        else { onAction(.setLoginItem(enabled)) }
                    }
                    .padding(rowInsets)
                    .id(PreferenceRow.login)
                }

                separator
                AutomaticUpdateChecksToggle(settings: settings, onFocus: { proxy?.scrollTo(PreferenceRow.updates) },
                                            onAction: onAction)
                .padding(rowInsets)
                .id(PreferenceRow.updates)
            }
            detail(settings.recordingStart == .ask
                   ? "Alla prossima call di Google Meet in Chrome, premi «Registra» quando compare «Call rilevata»."
                   : "Entra in una call di Google Meet in Chrome per avviare la registrazione.")
            if !model.state.includesNotes {
                Button("Prepara le note") { send(.enableNotes) }
                    .buttonStyle(TextButtonStyle(color: p.link))
                    .disabled(model.download == .cancelling)
            }
        }
    }

    private var footer: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { stepper; Spacer(minLength: 0); navigation }
            VStack(alignment: .trailing, spacing: 8) { stepper; navigation }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 66, alignment: .trailing)
    }

    private var navigation: some View {
        HStack(spacing: 8) {
            if model.state.position > 1 {
                button("Indietro") { send(.back) }.disabled(model.requesting != nil)
            }
            button(step == .preferences ? "Fine" : "Avanti", primary: true) { send(.next) }
                .disabled(!canAdvance)
        }
    }

    private var canAdvance: Bool {
        if model.requesting != nil { return false }
        switch step {
        case .screen: return !model.state.restartRequired && model.permission(.screenRecording) != .denied
        case .tools: return model.toolsReady(in: settings) && model.download.isReady
        case .projects:
            return model.skillsReady && !checkingTools && !model.copyingSkill
                && settings.projects.contains(where: model.projectReady)
        default: return true
        }
    }

    private var stepper: some View {
        let count = model.state.steps.count
        let position = model.state.position
        return HStack(spacing: 7) {
            HStack(spacing: 4) {
                ForEach(1...count, id: \.self) { index in
                    Circle()
                        .fill(index < position ? p.green : index == position ? Color.accentBlue : p.track)
                        .frame(width: 8, height: 8)
                }
            }
            Text("\(position) di \(count)").font(.system(size: detailSize)).foregroundStyle(p.sec)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Passaggio \(position) di \(count)")
    }

    private var rowInsets: EdgeInsets { EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12) }
    private var separator: some View { Hairline(color: p.sep).padding(.horizontal, 12) }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(p.groupBg, in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(p.groupEdge, lineWidth: 0.5).allowsHitTesting(false) }
    }

    private func detail(_ text: String) -> some View { Text(text).font(.system(size: detailSize)).foregroundStyle(p.sec) }

    private func badge(_ title: String, color: Color, background: Color) -> some View {
        Text(title).font(.system(size: detailSize, weight: .semibold)).foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 3).background(background, in: .capsule)
    }

    private func statusRow<Status: View>(_ title: String, subtitle: String, mono: Bool = false,
                                         @ViewBuilder _ status: () -> Status) -> some View {
        let label = VStack(alignment: .leading, spacing: 2) {
            Text(title).fontWeight(.medium)
            Text(subtitle).font(.system(size: detailSize, design: mono ? .monospaced : .default)).foregroundStyle(p.sec)
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { label; Spacer(minLength: 0); status().font(.system(size: detailSize)).fixedSize() }
            VStack(alignment: .leading, spacing: 5) { label; status().font(.system(size: detailSize)) }
        }
    }

    private func status(_ check: SetupCheck, account: Bool) -> some View {
        let title = switch check {
        case .checking: "Controllo in corso…"
        case .ready: "Pronto"
        case .missing: account ? "Accesso richiesto" : "Da installare"
        case .unverified: "Da verificare"
        case .failed: "Verifica non riuscita"
        }
        let symbol = switch check {
        case .checking: "hourglass"
        case .ready: "checkmark.circle.fill"
        case .missing: account ? "person.crop.circle.badge.exclamationmark" : "arrow.down.circle.fill"
        case .unverified, .failed: "exclamationmark.circle.fill"
        }
        return Label(title, systemImage: symbol).font(.system(size: detailSize))
            .foregroundStyle(check == .ready ? p.okText : check == .checking ? p.sec : p.warnText)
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

private extension SetupStep {
    var title: String {
        if let permission { return permission.title }
        switch self {
        case .tools: return "Prepara le note"
        case .projects: return "Progetti"
        case .preferences: return "Preferenze"
        case .screen, .microphone, .notifications: return ""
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
