import AVKit
import SwiftUI

/// AVKit's AppKit player: the SwiftUI `VideoPlayer` crashes at layout (a fatal error in `_AVKit_SwiftUI`).
private struct PlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .inline
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}

/// Keyframes, markers, speaker bands, playhead and time axis. A click plays the call from that moment.
struct TimelineBlock: View {
    @Bindable var model: NotesWindowModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.notesSnapshot) private var snapshot

    var body: some View {
        let theme = NotesTheme(scheme)
        let duration = max(model.duration, 1)
        let playable = model.videoURL != nil
        VStack(alignment: .leading, spacing: 6) {
            if let player = model.player, !snapshot {
                ZStack(alignment: .topTrailing) {
                    PlayerView(player: player)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: 280)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    Button(action: model.closePlayer) {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 16))
                            .foregroundStyle(.white.opacity(0.9), .black.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                    .padding(8)
                    .accessibilityLabel(L10n.text("close"))
                }
                .padding(.bottom, 4)
            }
            if !model.keyframes.isEmpty {
                HStack(spacing: 3) {
                    ForEach(Array(model.keyframes.enumerated()), id: \.offset) { index, frame in
                        keyframeTile(frame, index: index, theme: theme)
                            .onTapGesture { if playable { model.play(at: frame.tS) } }
                    }
                }
                .frame(height: 36)
                .accessibilityLabel(L10n.text("call_frames"))
            }
            if !model.markers.isEmpty {
                GeometryReader { proxy in
                    ForEach(Array(model.markers.enumerated()), id: \.offset) { _, marker in
                        FlagShape().fill(NotesTheme.flag)
                            .frame(width: 10, height: 12)
                            .position(x: proxy.size.width * marker.tS / duration - 1 + 5, y: 6)
                            .help(
                                [L10n.format("marker", NotesFormat.clock(marker.tS, callDuration: duration)), marker.note]
                                    .compactMap { $0 }.joined(separator: " · "))
                            .onTapGesture { if playable { model.play(at: marker.tS) } }
                    }
                }
                .frame(height: 14)
                .accessibilityLabel(L10n.text("markers"))
            }
            band(duration: duration, theme: theme, playable: playable)
            HStack {
                ForEach(Array(NotesFormat.axisLabels(duration: model.duration).enumerated()), id: \.offset) { index, label in
                    if index > 0 { Spacer(minLength: 0) }
                    Text(label)
                }
            }
            .font(.mono(10))
            .foregroundStyle(theme.secondary)
            if !playable {
                Text(L10n.text("video_unavailable")).font(.system(size: 11)).foregroundStyle(theme.secondary)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.separator).frame(height: 0.5) }
    }

    private func keyframeTile(_ frame: Keyframe, index: Int, theme: NotesTheme) -> some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(theme.keyframe[index % theme.keyframe.count])
            .overlay {
                if let image = frame.image {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .frame(maxWidth: .infinity)
            .help(NotesFormat.clock(frame.tS, callDuration: model.duration))
    }

    private func band(duration: Double, theme: NotesTheme, playable: Bool) -> some View {
        let styles = model.speakerStyles
        let turns = model.turns
        return GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(theme.track)
                ForEach(Array(turns.enumerated()), id: \.offset) { _, turn in
                    Rectangle()
                        .fill(styles[turn.speaker]?.color ?? theme.secondary)
                        .frame(width: max(1, width * (turn.endS - turn.startS) / duration))
                        .offset(x: width * turn.startS / duration)
                }
            }
            .frame(height: 12)
            .clipShape(Capsule())
            .overlay(alignment: .leading) {
                if let playhead = model.playhead {
                    RoundedRectangle(cornerRadius: 1).fill(theme.fg)
                        .frame(width: 2, height: 20)
                        .offset(x: width * min(playhead, duration) / duration - 1)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { location in
                if playable { model.play(at: max(0, min(duration, location.x / width * duration))) }
            }
        }
        .frame(height: 12)
        .accessibilityLabel(L10n.text("speaker_timeline"))
    }
}
