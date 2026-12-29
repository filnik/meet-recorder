import AppKit
import SwiftUI

/// Settings: projects (name, folder, account), how a recording starts and its mode, the remembered meetings, the
/// default folder of "Salva…", the quarantine days.
public struct SettingsView: View {
    public static let idealSize = CGSize(width: 600, height: 780)
    @Bindable var model: SettingsModel
    let loginItem: LoginItemModel?
    let onAction: ActionSink
    @State private var rejectedFolderEdit: UUID?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.renderOptions) private var render
    @Environment(\.dynamicTypeSize) private var typeSize

    public init(model: SettingsModel, loginItem: LoginItemModel? = nil, onAction: ActionSink) {
        self.model = model
        self.loginItem = loginItem
        self.onAction = onAction
    }

    public var body: some View {
        Group {
            if render.isStatic {
                form.frame(idealWidth: Self.idealSize.width)
            } else {
                ScrollView { form }
            }
        }
        .padding(.top, 20)
    }

    private var form: some View {
        let p = Palette.of(scheme)
        return VStack(alignment: .leading, spacing: 16) {
            if let loginItem {
                section(L10n.text("general"), note: nil, p) {
                    LoginItemToggle(model: loginItem) { onAction(.setLoginItem($0)) }
                        .padding(.horizontal, 12).padding(.vertical, 10)
                    Hairline(color: p.sep).padding(.horizontal, 12)
                    AutomaticUpdateChecksToggle(settings: model, onAction: onAction)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    Hairline(color: p.sep).padding(.horizontal, 12)
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.text("setup"))
                            Text(L10n.text("set_up_permissions_notes_and_preferences"))
                                .font(.system(size: 11)).foregroundStyle(p.sec)
                        }
                        Spacer(minLength: 0)
                        Button(L10n.text("reopen_setup")) { onAction(.reopenSetup) }
                            .buttonStyle(CapsuleButtonStyle())
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                }
            }
            section(L10n.text("projects"), note: L10n.text("choose_the_notes_engine_and_account"), p) {
                projects(p)
            }
            section(L10n.text("recording_2"), note: nil, p) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.text("recording_start"))
                        Text(model.recordingStart == .ask
                            ? L10n.text("asks_before_recording_when_you_join")
                            : L10n.text("records_automatically_a_few_seconds_after"))
                            .font(.system(size: 11)).foregroundStyle(p.sec)
                    }
                    Spacer(minLength: 0)
                    NativeMenuButton(
                        items: {
                            RecordingStartChoice.allCases.map { choice in
                                NativeMenuItem.action(choice.label, checked: choice == model.recordingStart) {
                                    model.recordingStart = choice
                                }
                            }
                        },
                        style: SmallButtonStyle(fontSize: 11, horizontalPadding: 9)
                    ) {
                        HStack(spacing: 7) {
                            Text(model.recordingStart.label)
                            Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(p.ter)
                        }
                    }
                    .accessibilityLabel(L10n.format("recording_start_2", model.recordingStart.label))
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                Hairline(color: p.sep).padding(.horizontal, 12)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.text("mode"))
                        Text(model.recordingMode.summary)
                            .font(.system(size: 11)).foregroundStyle(p.sec)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    ModeSegments(selection: $model.recordingMode)
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                Hairline(color: p.sep).padding(.horizontal, 12)
                Toggle(isOn: $model.floatingPanel) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.text("panel_while_recording"))
                        Text(model.floatingPanel
                            ? L10n.text("shows_the_timer_levels_and_mark")
                            : L10n.text("off_menu_bar_icon_only_the"))
                            .font(.system(size: 11)).foregroundStyle(p.sec)
                    }
                }
                .toggleStyle(SmallSwitchStyle())
                .padding(.horizontal, 12).padding(.vertical, 10)
                Hairline(color: p.sep).padding(.horizontal, 12)
                Toggle(isOn: $model.autoClose) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.text("close_after_10_seconds"))
                        Text(model.autoClose
                            ? L10n.text("closes_when_the_call_seems_over")
                            : L10n.text("off_waits_for_your_answer"))
                            .font(.system(size: 11)).foregroundStyle(p.sec)
                    }
                }
                .toggleStyle(SmallSwitchStyle())
                .padding(.horizontal, 12).padding(.vertical, 10)
                Hairline(color: p.sep).padding(.horizontal, 12)
                Toggle(isOn: $model.recordsPresentedScreen) {
                    Text(L10n.text("also_capture_the_screen_i_present"))
                }
                .toggleStyle(SmallSwitchStyle())
                .padding(.horizontal, 12).padding(.vertical, 10)
            }
            section(L10n.text("remembered_meetings"), note: L10n.text("the_recording_prompt_uses_the_mode"), p) {
                rememberedMeetings(p)
            }
            section(L10n.text("video"), note: nil, p) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.text("save_folder"))
                        Text(L10n.text("next_time_opens_the_last_folder")).font(.system(size: 11)).foregroundStyle(p.sec)
                    }
                    Spacer(minLength: 0)
                    Button { ProjectFolderPicker.choose(start: model.defaultSaveFolder) { model.defaultSaveFolder = $0 } } label: {
                        HStack(spacing: 7) {
                            Text(Fmt.tildePath(model.defaultSaveFolder)).font(.mono(11)).lineLimit(1).truncationMode(.middle)
                            Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(p.ter)
                        }
                    }
                    .buttonStyle(SmallButtonStyle(fontSize: 11, horizontalPadding: 9))
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
            }
            section(L10n.text("quarantine"), note: nil, p) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.text("days_before_deletion"))
                        Text(L10n.text("for_unsaved_videos_and_call_working")).font(.system(size: 11)).foregroundStyle(p.sec)
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 6) {
                        FieldBox(placeholder: "7", text: Binding(
                            get: { String(model.quarantineDays) },
                            set: { if let days = Int($0.filter(\.isNumber)) { model.quarantineDays = days } }
                        ), fontSize: 13)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 44)
                        .accessibilityLabel(L10n.text("days_before_deletion"))
                        VStack(spacing: 0) {
                            stepButton("chevron.up", L10n.text("more_days")) { model.quarantineDays += 1 }
                            stepButton("chevron.down", L10n.text("fewer_days")) { model.quarantineDays -= 1 }
                        }
                        .background(p.btnBg, in: .rect(cornerRadius: 6))
                        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(p.btnEdge, lineWidth: 0.5) }
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(p.fg)
        .padding([.horizontal, .bottom], 20)
        .frame(maxWidth: Self.idealSize.width, alignment: .leading)
        .onChange(of: model.projects) { onAction(.settingsChanged) }
        .onChange(of: model.codexStores) { onAction(.settingsChanged) }
        .onChange(of: model.defaultSaveFolder) { onAction(.settingsChanged) }
        .onChange(of: model.quarantineDays) { onAction(.settingsChanged) }
        .onChange(of: model.recordingStart) { onAction(.settingsChanged) }
        .onChange(of: model.floatingPanel) { onAction(.settingsChanged) }
        .onChange(of: model.autoClose) { onAction(.settingsChanged) }
        .onChange(of: model.recordsPresentedScreen) { onAction(.settingsChanged) }
        .onChange(of: model.recordingMode) { onAction(.settingsChanged) }
    }

    @ViewBuilder
    private func rememberedMeetings(_ p: Palette) -> some View {
        if model.rememberedMeetings.isEmpty {
            Text(L10n.text("no_remembered_meetings_add_them_from"))
                .font(.system(size: 12)).foregroundStyle(p.sec)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                rememberedGrid {
                    GridRow {
                        Text(L10n.text("meeting")).frame(maxWidth: .infinity, alignment: .leading)
                        Text(L10n.text("code")).frame(width: 110, alignment: .leading)
                        Text(L10n.text("mode")).frame(width: 90, alignment: .leading)
                        Color.clear.frame(width: 64, height: 1)
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(p.sec)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                Hairline(color: p.sep)
                if model.rememberedMeetings.count > 5 {
                    Group {
                        if render.isStatic {
                            rememberedRows(p).fixedSize(horizontal: false, vertical: true)
                        } else {
                            ScrollView { rememberedRows(p) }
                        }
                    }
                    .frame(height: 178, alignment: .top)
                    .clipped()
                } else {
                    rememberedRows(p)
                }
            }
        }
    }

    private func rememberedRows(_ p: Palette) -> some View {
        VStack(spacing: 0) {
            ForEach(model.rememberedMeetings) { meeting in
                rememberedRow(meeting, p)
                if meeting.id != model.rememberedMeetings.last?.id { Hairline(color: p.sep).padding(.horizontal, 12) }
            }
        }
    }

    private func rememberedGrid<Rows: View>(@ViewBuilder _ rows: () -> Rows) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 12) { rows() }
    }

    private func rememberedRow(_ meeting: RememberedMeetingRow, _ p: Palette) -> some View {
        rememberedGrid {
            GridRow {
                Text(meeting.displayName)
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(meeting.displayName)
                Text(meeting.code ?? "—").font(.mono(11)).foregroundStyle(p.ter).frame(width: 110, alignment: .leading)
                NativeMenuButton(
                    items: {
                        RecordingModeChoice.allCases.map { mode in
                            NativeMenuItem.action(mode.label, checked: mode == meeting.mode) {
                                onAction(.setRememberedMode(meeting.id, mode))
                            }
                        }
                    },
                    style: TextButtonStyle(color: p.fg)
                ) {
                    HStack(spacing: 5) {
                        Text(meeting.mode.label).font(.system(size: 12))
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 7, weight: .semibold)).foregroundStyle(p.sec)
                    }
                }
                .accessibilityLabel(L10n.format("mode_for", meeting.displayName, meeting.mode.label))
                .frame(width: 90, alignment: .leading)
                Button(L10n.text("forget")) { onAction(.forgetMeeting(meeting.id)) }
                    .buttonStyle(TextButtonStyle(color: p.link))
                    .frame(width: 64, alignment: .trailing)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private func section<Content: View>(
        _ title: String, note: String?, _ p: Palette, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).fontWeight(.semibold).padding(.leading, 4)
            if let note { Text(note).font(.system(size: 11)).foregroundStyle(p.sec).padding(.leading, 4) }
            VStack(alignment: .leading, spacing: 0) { content() }
                .background(p.groupBg, in: .rect(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(p.groupEdge, lineWidth: 0.5) }
        }
    }

    @ViewBuilder private func projects(_ p: Palette) -> some View {
        if typeSize.isAccessibilitySize {
            projectList(p, compact: true)
        } else {
            ViewThatFits(in: .horizontal) {
                projectList(p, compact: false).frame(minWidth: 536, idealWidth: 536)
                projectList(p, compact: true)
            }
        }
    }

    private func projectList(_ p: Palette, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !compact {
                HStack(spacing: 12) {
                    Text(L10n.text("name")).frame(width: 150, alignment: .leading)
                    Text(L10n.text("folder")).frame(maxWidth: .infinity, alignment: .leading)
                    Text(L10n.text("engine")).frame(width: 115, alignment: .leading)
                    Text(L10n.text("account")).frame(width: 110, alignment: .leading)
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(p.sec)
                .padding(.horizontal, 12).padding(.vertical, 8)
                Hairline(color: p.sep)
            }
            ForEach($model.projects) { $project in
                projectRow($project, p, compact: compact)
                if project.id != model.projects.last?.id { Hairline(color: p.sep).padding(.horizontal, 12) }
            }
            Button { addProject() } label: { Image(systemName: "plus").frame(width: 26, height: 22) }
                .accessibilityLabel(L10n.text("add_project"))
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(p.ter)
                .padding(.horizontal, 8).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .top) { Hairline(color: p.sep) }
        }
    }

    private func projectRow(_ project: Binding<ProjectSetting>, _ p: Palette, compact: Bool) -> some View {
        let value = project.wrappedValue
        let name = HStack(spacing: 4) {
            InlineField(text: project.name, fontSize: 12)
                .accessibilityLabel(L10n.text("project_name"))
                .frame(maxWidth: .infinity, alignment: .leading)
            RemoveProjectButton(model: model, project: value)
        }
        let folder = Button {
            ProjectFolderPicker.choose(start: value.path) { path in
                rejectedFolderEdit = model.updateProjectFolder(value.id, to: path) ? nil : value.id
            }
        } label: {
            Text(Fmt.tildePath(value.path))
                .font(.mono(11)).foregroundStyle(p.ter)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.format("folder_2", value.path))
        let engine = Group {
            if render.isStatic {
                renderedPicker(compact ? L10n.text("engine") : nil, value.engine.title)
            } else {
                Picker(L10n.text("engine"), selection: Binding(
                    get: { project.wrappedValue.engine },
                    set: { engine in
                        project.wrappedValue.engine = engine
                        project.wrappedValue.accountConfigDir = nil
                    }
                )) {
                    ForEach(ProjectNotesEngine.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
        }
        let account = accountMenu(project, p)
        return VStack(alignment: .leading, spacing: 8) {
            if compact {
                name
                folder
                engine
                account
            } else {
                HStack(spacing: 12) {
                    name.frame(width: 150, alignment: .leading)
                    folder
                    engine.labelsHidden().frame(width: 115)
                    account.frame(width: 110, alignment: .leading)
                }
            }
            if rejectedFolderEdit == value.id || model.hasDuplicateFolder(value) {
                Text(L10n.text("project_folder_already_used")).font(.system(size: 11)).foregroundStyle(p.errText)
            }
            if value.engine == .codex { codexOptions(project, compact: compact) }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private func accountMenu(_ project: Binding<ProjectSetting>, _ p: Palette) -> some View {
        let current = project.wrappedValue.accountConfigDir
        let engine = project.wrappedValue.engine
        return NativeMenuButton(
            items: {
                let accounts = model.choices(for: engine).map { dir in
                    NativeMenuItem.action(
                        .monoPair(engine.accountLabel(dir), dir.map { Fmt.tildePath($0) }), checked: dir == current
                    ) { project.wrappedValue.accountConfigDir = dir }
                }
                guard engine == .codex else { return accounts }
                return accounts + [.action(L10n.text("choose_directory")) {
                    ProjectFolderPicker.choose(start: current ?? "~/.codex") { path in
                        project.wrappedValue.accountConfigDir = model.chooseCodexDirectory(path)
                    }
                }]
            },
            style: TextButtonStyle(color: p.fg)
        ) {
            HStack(spacing: 5) {
                Text(engine.accountLabel(current)).font(.mono(12))
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 7, weight: .semibold)).foregroundStyle(p.sec)
            }
        }
        .accessibilityLabel(L10n.format("account_2", engine.accountLabel(current)))
    }

    private func codexOptions(_ project: Binding<ProjectSetting>, compact: Bool) -> some View {
        let value = project.wrappedValue
        let key = model.codexAccountKey(value.accountConfigDir)
        let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            if render.isStatic {
                let storage = switch model.codexStores[key] {
                case "file": L10n.text("file")
                case "keyring": L10n.text("keychain")
                default: L10n.text("automatic")
                }
                Text(value.codexModel.isEmpty ? L10n.text("default_codex_model") : value.codexModel)
                    .foregroundStyle(Palette.of(scheme).sec)
                    .frame(maxWidth: .infinity, alignment: .leading)
                renderedPicker(L10n.text("reasoning"), reasoningTitle(value.codexEffort))
                renderedPicker(L10n.text("credential_storage"), storage)
            } else {
                TextField(L10n.text("default_codex_model"), text: project.codexModel)
                    .accessibilityLabel(L10n.text("codex_model"))
                Picker(L10n.text("reasoning"), selection: project.codexEffort) {
                    ForEach(["minimal", "low", "medium", "high", "xhigh"], id: \.self) { effort in
                        Text(reasoningTitle(effort)).tag(effort)
                    }
                }
                Picker(L10n.text("credential_storage"), selection: Binding(
                    get: { model.codexStores[key] ?? "automatic" },
                    set: { model.codexStores[key] = $0 == "automatic" ? nil : $0 }
                )) {
                    Text(L10n.text("automatic")).tag("automatic")
                    Text(L10n.text("file")).tag("file")
                    Text(L10n.text("keychain")).tag("keyring")
                }
            }
        }
        .font(.system(size: 11))
    }

    private func reasoningTitle(_ effort: String) -> String {
        L10n.text("reasoning_" + effort)
    }

    private func renderedPicker(_ label: String?, _ value: String) -> some View {
        HStack(spacing: 6) {
            if let label {
                Text(label)
                Spacer(minLength: 0)
            }
            Label(value, systemImage: "chevron.up.chevron.down")
        }
    }

    private func stepButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 7, weight: .bold)).frame(width: 18, height: 12)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Palette.of(scheme).ter)
        .accessibilityLabel(label)
    }

    private func addProject() {
        ProjectFolderPicker.choose(start: NSHomeDirectory() + "/Documents/projects") { path in
            let project = ProjectSetting(name: (path as NSString).lastPathComponent, path: path, accountConfigDir: nil)
            model.addProject(project)
        }
    }

}

struct RemoveProjectButton: View {
    let model: SettingsModel
    let project: ProjectSetting
    @Environment(\.colorScheme) private var scheme

    var action: () -> Void {
        {
            model.projects.removeAll { $0.id == project.id }
            if model.selection == project.id { model.selection = nil }
        }
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: "minus.circle").frame(width: 26, height: 24)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Palette.of(scheme).ter)
        .accessibilityLabel(L10n.format("remove_named_project", project.name))
        .help(L10n.text("remove_project"))
    }
}

@MainActor
enum ProjectFolderPicker {
    static func choose(start: String, then apply: @escaping (String) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = L10n.text("choose")
        panel.directoryURL = URL(fileURLWithPath: (start as NSString).expandingTildeInPath)
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated { apply(url.path) }
        }
    }
}

/// A borderless text field that looks like plain text until edited; plain text in static renders.
struct InlineField: View {
    @Binding var text: String
    var fontSize: CGFloat
    @Environment(\.renderOptions) private var render

    var body: some View {
        if render.isStatic {
            Text(text).font(.mono(fontSize)).lineLimit(1)
        } else {
            TextField("", text: $text).textFieldStyle(.plain).font(.mono(fontSize))
        }
    }
}
