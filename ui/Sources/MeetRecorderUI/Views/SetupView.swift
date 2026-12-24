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
    @State private var rejectedFolderEdit: UUID?

    private enum PreferenceRow: Hashable { case autoClose, login, updates }

    public static let minimumSize = CGSize(width: 360, height: 360)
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
                let showsIllustration = area.size.width >= 700
                let illustrationWidth = min(340, area.size.width * 0.4)
                let detailWidth = area.size.width - 40 - (showsIllustration ? illustrationWidth + 20 : 0)
                let compactProjects = detailWidth < 420 || typeSize.isAccessibilitySize
                HStack(spacing: 20) {
                    if showsIllustration {
                        SetupIllustration(model: model, mode: settings.recordingMode, project: currentProject)
                            .frame(width: illustrationWidth)
                            .accessibilitySortPriority(0)
                    }
                    VStack(spacing: 0) {
                        if render.isStatic {
                            // ImageRenderer cannot render an AppKit scroll view. Draw its top viewport.
                            GeometryReader { viewport in
                                details(compactProjects: compactProjects)
                                    .frame(width: viewport.size.width)
                                    .frame(height: viewport.size.height, alignment: .top)
                                    .clipped()
                            }
                        } else {
                            ScrollViewReader { proxy in
                                ScrollView { details(proxy, compactProjects: compactProjects) }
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

    private func details(_ proxy: ScrollViewProxy? = nil, compactProjects: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if render.isStatic { heading }
            else {
                heading
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($headingFocused)
            }
            VStack(alignment: .leading, spacing: 16) { content(proxy, compactProjects: compactProjects) }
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
                badge(L10n.text("recommended"), color: p.tagText, background: p.tagBg)
            }
        }
        .font(.system(size: titleSize, weight: .semibold))
    }

    @ViewBuilder private func content(_ proxy: ScrollViewProxy?, compactProjects: Bool) -> some View {
        switch step {
        case .screen, .microphone, .notifications:
            if let kind = step.permission { permission(kind) }
        case .tools: tools
        case .projects: projects(compact: compactProjects)
        case .preferences: preferences(proxy)
        }
    }

    @ViewBuilder private func permission(_ kind: PermissionKind) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if kind == .notifications && typeSize.isAccessibilitySize {
                badge(L10n.text("recommended"), color: p.tagText, background: p.tagBg)
            }
            if kind == .notifications {
                Text(L10n.text("in_normal_mode_notifications_tell_you"))
                detail(L10n.text("answer_the_recording_prompt_from_the"))
            } else {
                Text(kind.purpose)
                if model.permission(kind) == .denied { detail(kind.deniedText) }
            }
        }
        .foregroundStyle(p.ter)

        card {
            VStack(alignment: .leading, spacing: 6) {
                if model.requesting == kind {
                    Label(L10n.text("waiting_for_macos"), systemImage: "hourglass")
                    if kind == .screenRecording {
                        button(L10n.text("open_system_settings")) { onAction(.openSystemSettings(kind)) }
                    }
                } else if kind == .screenRecording && model.state.restartRequired {
                    Label(L10n.text("restart_meet_recorder_to_apply_the"), systemImage: "arrow.clockwise")
                    detail(L10n.text("after_restarting_go_to_settings_general"))
                    button(L10n.text("quit_and_reopen"), primary: true) { send(.relaunch) }
                    if model.cannotRelaunch { detail(L10n.text("reopen_meet_recorder_from_the_applications")) }
                } else {
                    switch model.permission(kind) {
                    case .notDetermined:
                        Text(L10n.text("next_opens_the_macos_prompt"))
                    case .granted:
                        Label(L10n.text("allowed"), systemImage: "checkmark.circle.fill").foregroundStyle(p.okText)
                    case .denied:
                        Label(L10n.text("denied"), systemImage: "exclamationmark.circle").foregroundStyle(p.deniedText)
                        detail(kind == .notifications ? L10n.text("system_settings_notifications") : L10n.format("privacy_security", kind.title))
                        button(L10n.text("open_system_settings")) { onAction(.openSystemSettings(kind)) }
                        if kind == .screenRecording {
                            detail(L10n.text("if_macos_asks_you_to_reopen"))
                            button(L10n.text("i_granted_permission")) { send(.screenEnabled) }
                        }
                    }
                }
            }
            .padding(rowInsets)
        }
    }

    private var tools: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.text("whisper_cpp_transcribes_audio_on_your"))
                .foregroundStyle(p.ter)
            if model.toolsReady(in: settings), !ProjectNotesEngine.allCases.contains(where: {
                model.engineReady($0) || model.readyAlternate(for: $0, in: settings) != nil
            }) {
                detail(L10n.text("choose_a_different_account_in_projects"))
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
        case .codex: L10n.text("version_0_178_0_or_later")
        case .whisper: L10n.text("transcribes_audio_on_your_mac")
        case .python: L10n.text("3_9_or_later_on_your")
        case .account, .codexAccount: L10n.text("default_account")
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
                        if let alternate = model.readyAlternate(for: engine, in: settings) {
                            detail(L10n.format("alternate_account_ready", engine.accountLabel(alternate)))
                        } else {
                            loginHelp(.init(engine: engine, directory: nil), check: check)
                        }
                    } else if model.tools[binary] == .outdated {
                        detail(L10n.text("update_codex_to_check_account"))
                    }
                } else {
                    detail(toolHelp(tool, check: check))
                    if let command = model.installationCommand(for: tool) { copyCommand(tool, account: nil, command: command) }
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
            if tool == .account { detail(L10n.text("then_enter_login_in_claude")) }
        }
    }

    private func toolHelp(_ tool: SetupTool, check: SetupCheck) -> String {
        if check == .outdated {
            return L10n.text("update_codex_cli_with_homebrew")
        }
        if check == .failed {
            return L10n.format("check_failed_check_then_choose_check", tool.title)
        }
        switch tool {
        case .claude: return L10n.text("use_the_official_installer_to_install")
        case .account: return L10n.text("open_claude_in_terminal_and_sign")
        case .codex: return L10n.text("install_or_update_codex_cli_with")
        case .codexAccount: return L10n.text("run_the_command_in_terminal_to")
        case .whisper: return L10n.text("install_with_homebrew_then_choose_check")
        case .python: return L10n.text("install_a_supported_version_of_python")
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
        let copy = button(L10n.text("copy_command")) { send(.copyCommand(tool, account: account)) }
            .accessibilityLabel(L10n.format("copy_command_for", tool.title))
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
        Button(L10n.text("record_only_for_now")) { send(.skipNotes) }
            .buttonStyle(TextButtonStyle(color: p.link))
    }

    @ViewBuilder private var recheck: some View {
        if step == .tools {
            if checkingTools { detail(L10n.text("checking")) }
            button(L10n.text("check_again")) { send(.recheck) }.disabled(checkingTools)
        } else if step == .projects && (!model.skillsReady || settings.projects.contains(where: { !model.projectReady($0) })) {
            if !settings.projects.isEmpty { button(L10n.text("check_again")) { send(.recheck) }.disabled(checkingTools) }
        }
    }

    private var download: some View {
        card {
            VStack(alignment: .leading, spacing: 6) {
                if !model.download.isReady { Text(L10n.text("transcription_model")).fontWeight(.medium) }
                switch model.download {
                case .missing:
                    detail(L10n.text("starting_download_about_550_mb"))
                case .downloading(let progress):
                    if progress.name == SetupDownloadState.vadFile { detail(L10n.text("voice_detection")) }
                    if let fraction = progress.fraction {
                        Bar(fraction: fraction, fill: .accentBlue, track: p.track, height: 5)
                    } else if render.isStatic {
                        Capsule().fill(p.track).frame(height: 5)
                    } else {
                        ProgressView().progressViewStyle(.linear).accessibilityLabel(L10n.text("downloading"))
                    }
                    statusRow(L10n.text("downloading_2"), subtitle: transferDetail(progress)) {
                        button(L10n.text("cancel")) { send(.cancelDownload) }
                    }
                case .cancelling:
                    Label(L10n.text("canceling"), systemImage: "hourglass")
                case .cancelled(let written):
                    Label(L10n.text("download_canceled"), systemImage: "xmark.circle")
                    if written > 0 { detail(L10n.format("removed_of_downloaded_data", bytes(written))) }
                    button(L10n.text("retry")) { send(.download) }
                case .ready(let vadUnavailable), .cached(let vadUnavailable):
                    Label(L10n.text("model_ready"), systemImage: "checkmark.circle.fill").foregroundStyle(p.okText)
                    if vadUnavailable { detail(L10n.text("transcription_works_without_the_voice_detection")) }
                case .offline, .failed:
                    Label(model.download == .offline ? L10n.text("no_connection") : L10n.text("download_failed"),
                          systemImage: "exclamationmark.circle").foregroundStyle(p.deniedText)
                    button(L10n.text("retry")) { send(.download) }
                }
            }
            .padding(rowInsets)
        }
    }

    private func transferDetail(_ progress: SetupDownloadProgress) -> String {
        if let fraction = progress.fraction {
            return L10n.format("of", fraction.formatted(.percent.precision(.fractionLength(0))), bytes(progress.written), bytes(progress.total))
        }
        return progress.written > 0 ? L10n.format("downloaded_size", bytes(progress.written)) : L10n.text("calculating_size")
    }

    private func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .decimal)
    }

    private var skillLocations: some View {
        card {
            ForEach(model.skills) { location in
                VStack(alignment: .leading, spacing: 5) {
                    statusRow(L10n.text("call_notes_skill"), subtitle: Fmt.tildePath(location.path), mono: true) {
                        if location.check == .ready {
                            Label(L10n.text("skill_ready"), systemImage: "checkmark.circle.fill").foregroundStyle(p.okText)
                        } else if location.check == .failed {
                            Label(L10n.text("needs_checking"), systemImage: "exclamationmark.circle").foregroundStyle(p.deniedText)
                        } else if location.check == .missing && model.skills.count == 1 && !model.copyingSkill {
                            button(L10n.text("copy_skill"), primary: true) { send(.copySkill) }.disabled(checkingTools)
                        }
                    }
                    .help(location.path)
                    if let error = location.copyError {
                        detail(L10n.format("skill_copy_failed", error)).foregroundStyle(p.deniedText)
                    } else if location.check == .failed {
                        detail(L10n.format("check_the_skill_in_meet_recorder", Fmt.tildePath(location.path)))
                    } else if location.check == .ready && !model.copiedSkillPaths.contains(location.path) {
                        detail(L10n.text("a_working_copy_or_link_already"))
                    }
                }
                .padding(rowInsets)
                if location.id != model.skills.last?.id { separator }
            }
            if model.copyingSkill {
                Label(L10n.text("copying"), systemImage: "hourglass").padding(rowInsets)
            } else if !model.skillsReady && !(model.skills.count == 1 && model.skills[0].check == .missing) {
                HStack(spacing: 8) {
                    if model.skills.contains(where: { $0.check == .missing }) {
                        button(L10n.text("copy_skill"), primary: true) { send(.copySkill) }.disabled(checkingTools)
                    }
                }
                .padding(rowInsets)
            }
        }
    }

    private func projects(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.text("the_notes_command_runs_in_the"))
                .foregroundStyle(p.ter)
            card {
                if !compact {
                    projectColumns {
                        detail(L10n.text("name")).bold()
                    } folder: {
                        detail(L10n.text("folder")).bold()
                    } engine: {
                        detail(L10n.text("engine_and_account")).bold()
                    }
                    .padding(rowInsets)
                    separator
                }
                if settings.projects.isEmpty {
                    detail(L10n.text("no_projects_set_up")).padding(rowInsets)
                }
                ForEach($settings.projects) { $project in
                    let name = HStack(spacing: 4) {
                        InlineField(text: $project.name, fontSize: detailSize + 1)
                            .accessibilityLabel(L10n.text("project_name"))
                            .help(project.name)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        RemoveProjectButton(model: settings, project: project)
                    }
                    let folder = projectFolder($project)
                    let engine = projectAccount($project)
                    Group {
                        if compact {
                            VStack(alignment: .leading, spacing: 8) { name; folder; engine }
                        } else {
                            projectColumns { name } folder: { folder } engine: { engine }
                        }
                    }
                    .padding(rowInsets)
                    .background(selectedProject == project.id ? p.tagBg : .clear)
                    .contentShape(Rectangle())
                    .simultaneousGesture(TapGesture().onEnded { selectedProject = project.id })
                    .accessibilityAction(named: Text(L10n.text("select_project"))) { selectedProject = project.id }
                    separator
                }
                button(L10n.text("add_project"), symbol: "plus") {
                    ProjectFolderPicker.choose(start: "~/Documents/projects") { path in
                        let engine = model.preferredEngine
                        let directory = model.readyAccount(for: engine, in: settings)
                        let project = ProjectSetting(name: URL(fileURLWithPath: path).lastPathComponent,
                                                     path: path, accountConfigDir: directory, engine: engine)
                        selectedProject = settings.addProject(project)
                    }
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
                            detail(L10n.format("install_in_set_up_notes", account.engine.title))
                        }
                    }
                    .padding(rowInsets)
                }
            }
            if !settings.projects.isEmpty {
                detail(L10n.text("the_name_comes_from_the_folder"))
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
                chooseProjectFolder(project.wrappedValue)
            } label: {
                Text(Fmt.tildePath(path)).font(.system(size: detailSize, design: .monospaced))
                    .multilineTextAlignment(.leading).lineLimit(2).truncationMode(.middle)
            }
            .buttonStyle(.plain)
            .help(path)
            .accessibilityLabel(L10n.format("folder_2", path))
            if rejectedFolderEdit == project.wrappedValue.id || settings.hasDuplicateFolder(project.wrappedValue) {
                detail(L10n.text("project_folder_already_used")).foregroundStyle(p.deniedText)
            }
            if model.unavailableProjects.contains(project.wrappedValue.id) {
                detail(L10n.text("project_folder_not_found")).foregroundStyle(p.deniedText)
                button(L10n.text("choose")) { chooseProjectFolder(project.wrappedValue) }
            }
        }
    }

    private func chooseProjectFolder(_ project: ProjectSetting) {
        ProjectFolderPicker.choose(start: project.path) { path in
            rejectedFolderEdit = settings.updateProjectFolder(project.id, to: path) ? nil : project.id
        }
    }

    private func projectAccount(_ project: Binding<ProjectSetting>) -> some View {
        let engine = project.wrappedValue.engine
        return VStack(alignment: .leading, spacing: 4) {
            if render.isStatic {
                detail(engine.title)
            } else {
                Picker(L10n.text("engine"), selection: Binding(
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
            Picker(L10n.text("account"), selection: selection) {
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
            Text(L10n.text("mode"))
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
                        Text(L10n.text("close_after_10_seconds"))
                        detail(settings.autoClose ? L10n.text("closes_when_the_call_seems_over") : L10n.text("off_waits_for_your_answer"))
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
                   ? L10n.text("on_your_next_google_meet_call")
                   : L10n.text("join_a_google_meet_call_in"))
            if !model.state.includesNotes {
                Button(L10n.text("set_up_notes")) { send(.enableNotes) }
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
                button(L10n.text("back")) { send(.back) }.disabled(model.requesting != nil)
            }
            button(step == .preferences ? L10n.text("done") : L10n.text("next"), primary: true) { send(.next) }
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
            Text(L10n.format("of_2", position, count)).font(.system(size: detailSize)).foregroundStyle(p.sec)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.format("step_of", position, count))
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
        case .checking: L10n.text("checking")
        case .ready: L10n.text("ready")
        case .missing: account ? L10n.text("sign_in_required") : L10n.text("install_required")
        case .outdated: L10n.text("version_too_old")
        case .unverified: L10n.text("needs_checking")
        case .failed: L10n.text("check_failed")
        }
        let symbol = switch check {
        case .checking: "hourglass"
        case .ready: "checkmark.circle.fill"
        case .missing: account ? "person.crop.circle.badge.exclamationmark" : "arrow.down.circle.fill"
        case .outdated, .unverified, .failed: "exclamationmark.circle.fill"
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
        case .tools: return L10n.text("set_up_notes")
        case .projects: return L10n.text("projects")
        case .preferences: return L10n.text("preferences")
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
