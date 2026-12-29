import CoreGraphics
import Foundation

/// What goes into the video in place of the Meet window.
public enum PresentedSource: Sendable, Hashable {
    case display(CGDirectDisplayID)
    case window(CGWindowID)

    /// For the log: never a title or an app's name.
    var kind: String {
        switch self {
        case .display: "display"
        case .window: "window"
        }
    }

    var id: Int {
        switch self {
        case .display(let id), .window(let id): Int(id)
        }
    }
}

/// Whose frames go into the video: the presented screen's or window's (both `display` here) from its first one until
/// its stream closes or the window is minimized, else the Meet window's. Times are seconds of the video.
struct VideoSource {
    /// The last picture in the video is of what is presented.
    private(set) var showsDisplay = false
    /// The presentation is over, and the video is still to get a picture of the Meet window.
    private(set) var owesWindow = false
    private var stretches: [CallMeta.Interval] = []
    private var last = -1.0

    /// True when a frame of `source` at `seconds` goes into the video; the writer wants times that only grow.
    mutating func takes(_ source: FramesManifest.Source, at seconds: Double) -> Bool {
        guard seconds > last, source == .display || !showsDisplay || owesWindow else { return false }
        last = seconds
        if source == .display, !showsDisplay { stretches.append(.init(startS: seconds, endS: seconds)) }
        if source == .window { close(at: seconds) }
        showsDisplay = source == .display
        owesWindow = false
        return true
    }

    /// The next frame of the Meet window goes into the video again.
    mutating func endDisplay() { owesWindow = showsDisplay }

    /// The stretches of a video of `seconds` with what is presented, to a tenth of a second.
    mutating func presented(until seconds: Double) -> [CallMeta.Interval] {
        close(at: seconds)
        return stretches.map { .init(startS: $0.startS.rounded(1), endS: $0.endS.rounded(1)) }.filter { $0.startS < $0.endS }
    }

    private mutating func close(at seconds: Double) {
        guard showsDisplay else { return }
        stretches[stretches.count - 1].endS = max(seconds, stretches[stretches.count - 1].startS)
    }
}

/// Whether the user is presenting in Meet, and what goes into the video for it. Each share has its own bar, a Chrome
/// window whose ID stays the same until the share ends: everything below is about the share of `bar`. Pure: no I/O.
public struct Presenting: Sendable, Equatable {
    public enum Share: String, Sendable, Equatable {
        case screen
        /// A window, or a wording of the bar that is not known to mean the screen.
        case other
    }

    /// What the system log has said of this share.
    private enum Word: Equatable {
        case nothing
        /// The first window or display it proved: no other one enters in the same share.
        case proven(PresentedSource)
        /// It was not read from the start, so a capture that begins now may not be Meet's.
        case late
        /// It could not tell what is captured. Nothing else enters: when Meet's capture ends, another site's would be
        /// left alone and look proven.
        case doubt
    }

    static let host = "meet.google.com"
    /// The host as a word of its own: not a part of a longer one, nor the start of a URL. Chinese and Japanese put no space
    /// around it, and a full stop may end the sentence.
    private static let hostAlone = #"(?<![A-Za-z0-9._/-])meet\.google\.com(?![A-Za-z0-9_/-]|\S*[.:][\p{L}\p{N}])"#
    /// "Screen" in the bar's text (Chrome 159): English, Italian, Spanish, Catalan, French, Portuguese, German, Dutch.
    static let screenWords = ["screen", "schermo", "pantalla", "écran", "ecrã", "tela", "bildschirm", "scherm"]

    public private(set) var share: Share?
    /// The presented display when the system log says nothing, chosen when the share starts: moving the Meet window later
    /// does not change what is presented.
    var guess: CGDirectDisplayID?
    private var bar: CGWindowID?
    private var missed = 0
    private var word = Word.nothing

    public init() {}

    /// Feed it each new reading once, nil for one that failed. True when a share started, changed or ended.
    public mutating func observe(_ snapshot: CallSnapshot?) -> Bool {
        let before = (bar, share)
        if let shown = snapshot?.windows.first(where: { $0.role == .sharingBar }) {
            if shown.id != bar { self = Presenting() }
            (bar, share, missed) = (shown.id, Self.share(title: shown.title), 0)
        } else {
            missed += 1
            if missed >= Settings.presentingMissedReadings { share = nil }
        }
        return (bar, share) != before
    }

    /// What goes into the video, nil for the Meet window: the only place that decides it. `capture` is what the system
    /// log says of the Meet window's process. A wrong window or display would record something that is not shared, so
    /// every doubt gives the Meet window.
    mutating func source(_ capture: Capture, meet: CGWindowID?) -> PresentedSource? {
        guard let share else { return nil }
        switch word {
        case .nothing:
            if capture.isUnclear { word = .doubt } else if let target = capture.target { word = .proven(target) }
        case .proven(.window) where capture.isUnclear: word = .doubt
        case .late where !capture.live.isEmpty: word = .doubt
        case .proven, .late, .doubt: break
        }
        switch word {
        case .proven(let source):
            switch source {
            case .window(let id): return capture.target == source && share == .other && id != meet ? source : nil
            // A second capture does not end a screen that is still being captured.
            case .display:
                return capture.target == source || share == .screen && capture.live.contains(source) ? source : nil
            }
        case .nothing, .late:
            guard share == .screen, capture.live.isEmpty, capture.next == nil else { return nil }
            return guess.map(PresentedSource.display)
        case .doubt:
            return nil
        }
    }

    /// The system log is read from now on, or no longer: a window does not come back in this share, and a display that
    /// was proven does as the guess.
    mutating func logSwitched() {
        switch word {
        case .proven(.display(let id)): (guess, word) = (id, .late)
        case .nothing, .late: word = .late
        case .proven(.window), .doubt: word = .doubt
        }
    }

    /// The user stopped the capture of what is presented from macOS's menu: nothing else is captured in this share.
    mutating func refuse() { word = .doubt }

    static func share(title: String) -> Share {
        let text = title.replacingOccurrences(of: host, with: "").lowercased()
        return screenWords.contains { text.contains($0) } ? .screen : .other
    }

    /// What a Chrome window with this title and height is. The bar and the dialog name Meet's host inside a sentence, in
    /// every language of Chrome; a page shows its URL or its own title.
    static func role(title: String, height: Double) -> CallWindow.Role {
        guard title != host, title.range(of: hostAlone, options: .regularExpression) != nil else { return .page }
        return height <= Settings.sharingBarMaxHeight ? .sharingBar : .sharingDialog
    }

    /// The display being presented, when the system log does not name it: with more than one it is taken to be the
    /// largest of those without the Meet window.
    static func display(among displays: [CGDirectDisplayID: CGRect], meet: CGRect?) -> CGDirectDisplayID? {
        func overlap(_ frame: CGRect) -> CGFloat {
            guard let shared = meet.map({ $0.intersection(frame) }), !shared.isNull else { return 0 }
            return shared.width * shared.height
        }
        let sorted = displays.sorted { $0.key < $1.key }
        guard sorted.count > 1 else { return sorted.first?.key }
        let host = sorted.max { overlap($0.value) < overlap($1.value) }
        guard let host, overlap(host.value) > 0 else { return sorted.first { $0.value.origin == .zero }?.key }
        return sorted.filter { $0.key != host.key }
            .max { $0.value.width * $0.value.height < $1.value.width * $1.value.height }?.key
    }
}
