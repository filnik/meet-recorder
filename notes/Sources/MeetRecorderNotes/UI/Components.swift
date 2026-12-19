import SwiftUI

/// Rounded pill button of the canvas: white with a hairline, or blue when primary.
struct PillButtonStyle: ButtonStyle {
    var primary = false
    var height: CGFloat = 26
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let theme = NotesTheme(scheme)
        configuration.label
            .font(.system(size: 13, weight: primary ? .semibold : .regular))
            .foregroundStyle(primary ? Color.white : theme.fg)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 14)
            .frame(height: height)
            .background(
                Capsule().fill(primary ? NotesTheme.primary : theme.buttonBackground)
                    .shadow(color: .black.opacity(primary || theme.dark ? 0 : 0.08), radius: 1, y: 1)
            )
            .overlay(Capsule().strokeBorder(primary ? .clear : theme.buttonEdge, lineWidth: 0.5))
            .opacity(configuration.isPressed ? 0.75 : isEnabled ? 1 : 0.45)
            .contentShape(Capsule())
    }
}

/// Small underlined secondary link: "Mostra log".
struct LinkButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11))
            .lineLimit(1)
            .underline()
            .foregroundStyle(NotesTheme(scheme).secondary)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

struct Dot: View {
    var color: Color
    var size: CGFloat = 8

    var body: some View {
        Circle().fill(color).frame(width: size, height: size)
    }
}

/// `▶ 12:41`: plays the call from that moment; dimmed when the video is gone.
struct TimeChip: View {
    var seconds: Double
    var duration: Double
    var enabled: Bool
    var action: (Double) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = NotesTheme(scheme)
        let label = NotesFormat.clock(seconds, callDuration: duration)
        Button {
            action(seconds)
        } label: {
            HStack(spacing: 3) {
                PlayTriangle().fill(theme.link).frame(width: 6, height: 7)
                Text(label).font(.mono(11, .semibold))
            }
            .foregroundStyle(theme.link)
            .padding(.horizontal, 5)
            .frame(height: 18)
            .background(RoundedRectangle(cornerRadius: 5).fill(theme.highlight))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
        .help(enabled ? L10n.format("play_from", label) : L10n.text("video_unavailable"))
        .accessibilityLabel(L10n.format("play_from", label))
        .fixedSize()
    }
}

struct PlayTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.minX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            p.closeSubpath()
        }
    }
}

/// The marker flag of the timeline.
struct FlagShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 10
        let sy = rect.height / 12
        return Path { p in
            p.move(to: CGPoint(x: 1.2 * sx, y: 1.4 * sy))
            p.addLine(to: CGPoint(x: 7.8 * sx, y: 1.4 * sy))
            p.addLine(to: CGPoint(x: 6.3 * sx, y: 3.9 * sy))
            p.addLine(to: CGPoint(x: 7.8 * sx, y: 6.4 * sy))
            p.addLine(to: CGPoint(x: 1.2 * sx, y: 6.4 * sy))
            p.closeSubpath()
            p.addRect(CGRect(x: 0.6 * sx, y: 1 * sy, width: 1.2 * sx, height: 10.5 * sy))
        }
    }
}

struct SectionBlock<Content: View>: View {
    var title: String
    var count: Int?
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = NotesTheme(scheme)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text(title).font(.system(size: 13, weight: .bold)).foregroundStyle(theme.fg)
                if let count {
                    Text("\(count)").font(.system(size: 13)).foregroundStyle(theme.secondary)
                }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SpeakerChip: View {
    var name: String
    var color: Color
    var time: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = NotesTheme(scheme)
        HStack(spacing: 6) {
            Dot(color: color)
            Text(name).foregroundStyle(theme.fg)
            Text(time).monospacedDigit().foregroundStyle(theme.secondary)
        }
        .font(.system(size: 12))
        .lineLimit(1)
        .padding(.horizontal, 9)
        .frame(height: 24)
        .background(Capsule().fill(theme.chip))
    }
}

/// Wraps its children like text.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map { $0.width }.max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            if !rows[rows.count - 1].indices.isEmpty && rows[rows.count - 1].width + spacing + size.width > width {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.indices.isEmpty }
    }
}

/// The step icons of the phase list.
struct PhaseIcon: View {
    enum Kind { case done, running, pending, failed }

    var kind: Kind
    @Environment(\.colorScheme) private var scheme
    @Environment(\.notesSnapshot) private var snapshot

    var body: some View {
        let theme = NotesTheme(scheme)
        switch kind {
        case .done:
            ZStack {
                Circle().fill(theme.ok)
                CheckMark().stroke(.white, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                    .frame(width: 6, height: 5)
            }
            .frame(width: 14, height: 14)
        case .running:
            Spinner(size: 14)
        case .pending:
            Circle().strokeBorder(theme.track, lineWidth: 1.4).frame(width: 12, height: 12).padding(1)
        case .failed:
            ErrorDot()
        }
    }
}

struct CheckMark: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.5))
            p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.35, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        }
    }
}

struct ErrorDot: View {
    var body: some View {
        ZStack {
            Circle().fill(NotesTheme.errorDot)
            VStack(spacing: 1.5) {
                Capsule().fill(.white).frame(width: 1.7, height: 4.8)
                Circle().fill(.white).frame(width: 1.8, height: 1.8)
            }
        }
        .frame(width: 14, height: 14)
    }
}

/// The ring with a quarter arc; it turns unless the view is a render.
struct Spinner: View {
    var size: CGFloat = 13
    @Environment(\.colorScheme) private var scheme
    @Environment(\.notesSnapshot) private var snapshot

    var body: some View {
        let theme = NotesTheme(scheme)
        let ring = ZStack {
            Circle().stroke(theme.track, lineWidth: 1.8)
            Circle().trim(from: 0, to: 0.25).stroke(theme.fg, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(0.9)
        .frame(width: size, height: size)
        if snapshot {
            ring
        } else {
            TimelineView(.animation) { context in
                ring.rotationEffect(.degrees(context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1) * 360))
            }
        }
    }
}

/// The red box of every error state, with "Mostra log" on the left and the actions on the right.
struct ErrorBox<Actions: View>: View {
    var message: String
    var detail: String?
    var onShowLog: (() -> Void)?
    @ViewBuilder var actions: Actions
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = NotesTheme(scheme)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                ErrorDot().padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(message).font(.system(size: 12, weight: .semibold)).foregroundStyle(theme.error)
                    if let detail {
                        Text(detail).font(.system(size: 12)).foregroundStyle(theme.tertiary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            // "Mostra log" never wraps: next to the buttons when they all fit, on its own line below them otherwise.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    showLog
                    Spacer(minLength: 0)
                    actions
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Spacer(minLength: 0)
                        actions
                    }
                    showLog
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9).fill(theme.errorBackground))
    }

    @ViewBuilder private var showLog: some View {
        if let onShowLog { ShowLogLink(action: onShowLog) }
    }
}

/// "Mostra log", always on one line: a narrow box moves it, never wraps it.
struct ShowLogLink: View {
    var action: () -> Void

    var body: some View {
        Button(L10n.text("show_log"), action: action).buttonStyle(LinkButtonStyle()).fixedSize()
    }
}

/// Close, minimise and zoom, drawn only in renders: a real window has its own.
struct TrafficLights: View {
    var body: some View {
        HStack(spacing: 8) {
            Dot(color: Color(hex: 0xFF5F57), size: 12)
            Dot(color: Color(hex: 0xFEBC2E), size: 12)
            Dot(color: Color(hex: 0x28C840), size: 12)
        }
    }
}
