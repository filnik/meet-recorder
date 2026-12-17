import SwiftUI

/// Diagram of the Mac surface affected by this step. No native consent UI is embedded in the setup window.
struct SetupIllustration: View {
    var step: SetupStep
    var mode: RecordingModeChoice
    var download: SetupDownloadState
    @Environment(\.colorScheme) private var scheme

    private var p: Palette { Palette.of(scheme) }

    var body: some View {
        VStack {
            switch step {
            case .welcome, .screen, .microphone: meet
            case .notifications: notification
            case .tools: terminal
            case .model: model
            case .skill, .projects: finder
            case .preferences: modes
            case .finish: menuBar
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 12)
                .fill(LinearGradient(colors: scheme == .light
                    ? [Color(hex: 0xE6EBF3), Color(hex: 0xDCE2EC)]
                    : [Color(hex: 0x323A49), Color(hex: 0x262C38)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(p.groupEdge, lineWidth: 0.5) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(alternative)
    }

    private var alternative: String {
        switch step {
        case .welcome: "Finestra di Google Meet in Chrome"
        case .screen: "Il contorno rosso delimita la finestra di Meet. Meet Recorder cattura anche l’audio della call."
        case .microphone: "Il microfono registra la tua voce su una traccia separata."
        case .notifications: "Esempio di notifica Registrazione avviata."
        case .tools: "Il Terminale sul Mac."
        case .model: "Il modello viene salvato nella cache di whisper.cpp."
        case .skill: "La cartella call-notes contiene la skill e i suoi script."
        case .projects: "Il Finder mostra la cartella del progetto."
        case .preferences: "Normale mostra un anello, poi un pallino rosso e il tempo. Discreta mostra un meno, poi un più."
        case .finish: "L’icona di Meet Recorder è evidenziata nella barra dei menu."
        }
    }

    private var meet: some View {
        VStack(alignment: .leading, spacing: 9) {
            desktopWindow(title: "meet.google.com") {
                VStack(spacing: 5) {
                    let colors = [Color(hex: 0x6251C4), Color(hex: 0x277A65), Color(hex: 0xA45B25), Color(hex: 0x5F6368)]
                    ForEach(0..<2, id: \.self) { row in
                        HStack(spacing: 5) {
                            ForEach(0..<2, id: \.self) { column in
                                let tile = row * 2 + column
                                Circle().fill(colors[tile])
                                    .overlay {
                                        Image(systemName: tile == 3 && step == .microphone ? "mic.fill" : "person.fill")
                                            .foregroundStyle(.white).font(.system(size: 12))
                                    }
                                    .frame(width: 26, height: 26)
                                    .frame(maxWidth: .infinity, minHeight: 34)
                                    .background(Color(hex: 0x3C4043), in: .rect(cornerRadius: 4))
                            }
                        }
                    }
                    HStack(spacing: 6) {
                        Image(systemName: "mic.fill")
                        Image(systemName: "video.fill")
                        Image(systemName: "phone.down.fill")
                            .padding(4).background(Color.recRed, in: .capsule)
                    }
                    .font(.system(size: 10)).foregroundStyle(.white)
                }
                .padding(7)
                .background(Color(hex: 0x202124))
            }
            .padding(step == .screen ? 5 : 0)
            .overlay {
                if step == .screen {
                    RoundedRectangle(cornerRadius: 11)
                        .strokeBorder(Color.recRed, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                }
            }
            if step == .screen || step == .microphone {
                Label(step == .screen ? "Audio della call" : "Traccia «Tu»", systemImage: "waveform")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(p.btnBg, in: .capsule)
            }
        }
    }

    private var notification: some View {
        HStack(alignment: .top, spacing: 10) {
            AppMark(size: 23, ringColor: p.fg, dotColor: .recRed)
            VStack(alignment: .leading, spacing: 4) {
                Text("Meet Recorder").font(.caption)
                Text("Registrazione avviata").fontWeight(.semibold)
                Text("Google Meet").foregroundStyle(p.sec)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(p.btnBg, in: .rect(cornerRadius: 14))
        .shadow(color: .black.opacity(0.13), radius: 11, y: 5)
    }

    private var terminal: some View {
        desktopWindow(title: "Terminale") {
            VStack(alignment: .leading, spacing: 9) {
                Text("$ claude")
                Text("$ whisper-cli")
                Text("$ python3 --version")
            }
            .font(.system(.caption, design: .monospaced))
            .foregroundStyle(Color(hex: 0xE8E8EA))
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(hex: 0x252731))
        }
    }

    private var model: some View {
        desktopWindow(title: "models") {
            VStack(alignment: .leading, spacing: 10) {
                Label("ggml-large-v3-turbo-q5_0.bin", systemImage: "doc.fill")
                    .font(.system(.caption, design: .monospaced))
                if case .downloading(_, let fraction) = download {
                    Capsule().fill(p.track).frame(height: 5).overlay(alignment: .leading) {
                        GeometryReader { area in
                            Capsule().fill(Color.accentBlue).frame(width: area.size.width * (fraction ?? 0))
                        }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var finder: some View {
        desktopWindow(title: step == .skill ? "skills" : "Progetti") {
            HStack(spacing: 10) {
                Image(systemName: "folder.fill").font(.title2).foregroundStyle(p.link)
                Text(step == .skill ? "call-notes" : "helios-product").font(.system(.caption, design: .monospaced))
                Spacer(minLength: 0)
            }
            .padding(14)
        }
    }

    private var modes: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(RecordingModeChoice.allCases, id: \.self) { choice in
                VStack(alignment: .leading, spacing: 7) {
                    Text(choice.label).font(.caption.weight(.semibold))
                    HStack(spacing: 7) {
                        MenuBarLabelView(state: MenuBarState(activity: .idle, mode: choice))
                        Image(systemName: "arrow.right").font(.caption).foregroundStyle(p.sec)
                        MenuBarLabelView(state: MenuBarState(activity: .recording(elapsed: 768), mode: choice))
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(p.btnBg, in: .rect(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(choice == mode ? Color.accentBlue : p.groupEdge, lineWidth: 1)
                }
            }
        }
    }

    private var menuBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 9) {
                Image(systemName: "apple.logo")
                Spacer(minLength: 2)
                MenuBarLabelView(state: MenuBarState(activity: .idle, mode: mode))
                    .padding(2)
                    .background(p.tagBg, in: .rect(cornerRadius: 5))
                    .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(Color.accentBlue, lineWidth: 1) }
                Image(systemName: "wifi")
                Image(systemName: "battery.100")
            }
            .font(.caption).padding(7)
            .background(p.btnBg, in: .rect(cornerRadius: 8))
            Label("Meet Recorder", systemImage: "arrow.up")
                .font(.caption.weight(.semibold))
        }
    }

    private func desktopWindow<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach([UInt32(0xFF5F57), 0xFEBC2E, 0x28C840], id: \.self) { color in
                    Circle().fill(Color(hex: color)).frame(width: 6, height: 6)
                }
                Text(title).font(.caption)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .padding(7)
            Hairline(color: p.sep)
            content()
        }
        .background(p.btnBg)
        .clipShape(.rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(p.groupEdge, lineWidth: 0.5) }
        .shadow(color: .black.opacity(0.16), radius: 11, y: 7)
    }
}
