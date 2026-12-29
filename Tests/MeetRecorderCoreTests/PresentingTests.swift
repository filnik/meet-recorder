import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit
import Testing
@testable import MeetRecorderCore

/// The screen the user presents: when a share is on, which display it is, and whose frames go into the video.
struct PresentingTests {
    let chrome = "com.google.Chrome"
    let bar = CallWindow(
        id: 90, title: "meet.google.com sta condividendo il tuo schermo.", bundle: "com.google.Chrome", matches: true,
        area: 577 * 60, role: .sharingBar)
    let meet = CallWindow(id: 7, title: "Meet - Weekly sync", bundle: "com.google.Chrome", matches: true)

    /// The built-in display and an external one on its right.
    let displays: [CGDirectDisplayID: CGRect] = [
        1: CGRect(x: 0, y: 0, width: 1728, height: 1117), 4: CGRect(x: 1728, y: 0, width: 1920, height: 1080),
    ]

    func snapshot(_ windows: CallWindow...) -> CallSnapshot { CallSnapshot(windows: windows, chromeInput: true) }

    // MARK: The share

    @Test(arguments: [
        ("meet.google.com sta condividendo il tuo schermo.", 60.0, CallWindow.Role.sharingBar),
        ("meet.google.com is sharing your screen.", 60, .sharingBar),
        ("Scegli cosa condividere con meet.google.com", 609, .sharingDialog),
        ("meet.google.com/abc-defg-hij", 992, .page),
        ("meet.google.com", 992, .page),
        ("Meet - Design review/Quarterly goals", 992, .page),
        ("Meet - Design review/Quarterly goals", 60, .page),
        ("Google Meet", 992, .page),
        // The host alone, wherever the sentence puts it.
        ("Your screen is shared with meet.google.com.", 60, .sharingBar),
        ("meet.google.com正在共享您的屏幕。", 60, .sharingBar),
        ("與meet.google.com分享的內容", 609, .sharingDialog),
        ("meet.google.com.example.org is sharing your screen.", 60, .page),
        ("meet.google.com.пример is sharing your screen.", 60, .page),
        ("meet.google.community is sharing your screen.", 60, .page),
        ("meet.google.com-example.org is sharing your screen.", 60, .page),
        ("meet.google.com:8443 is sharing your screen.", 60, .page),
        ("notmeet.google.com is sharing your screen.", 60, .page),
        ("not.meet.google.com is sharing your screen.", 60, .page),
        ("not-meet.google.com is sharing your screen.", 60, .page),
    ])
    func `the sharing bar and the dialog are told from pages`(title: String, height: Double, role: CallWindow.Role) {
        #expect(Presenting.role(title: title, height: height) == role)
    }

    @Test(arguments: [
        ("meet.google.com sta condividendo il tuo schermo.", Presenting.Share.screen),
        ("meet.google.com is sharing your screen.", .screen),
        ("meet.google.com teilt deinen Bildschirm.", .screen),
        ("meet.google.com sta condividendo una finestra.", .other),
        ("meet.google.com is sharing a window.", .other),
        ("meet.google.com is sharing a tab.", .other),
    ])
    func `only the wording for the screen means the screen`(title: String, share: Presenting.Share) {
        #expect(Presenting.share(title: title) == share)
    }

    @Test func `a share starts with the bar and survives one reading without it and ends at the second`() {
        var presenting = Presenting()
        let readings = [
            snapshot(meet), snapshot(meet, bar), snapshot(meet, bar), snapshot(), snapshot(bar), snapshot(meet), snapshot(meet),
        ]
        var changes: [Bool] = []
        var shares: [Presenting.Share?] = []
        for reading in readings {
            changes.append(presenting.observe(reading))
            shares.append(presenting.share)
        }
        #expect(changes == [false, true, false, false, false, false, true])
        #expect(shares == [nil, .screen, .screen, .screen, .screen, .screen, nil])
    }

    @Test func `the dialog to choose what to share is not a share`() {
        var presenting = Presenting()
        let dialog = CallWindow(
            id: 91, title: "Scegli cosa condividere con meet.google.com", bundle: chrome, matches: true, role: .sharingDialog)
        let changed = presenting.observe(snapshot(meet, dialog))
        #expect(!changed && presenting.share == nil)
    }

    @Test func `the sharing bar alone is neither a Meet window nor a call`() {
        #expect(snapshot(bar).meetWindows.isEmpty)
        #expect(!snapshot(bar).inCall)
        #expect(snapshot(bar, meet).meetWindows == [meet])
    }

    // MARK: The display

    @Test func `the presented display is the one without the Meet window`() {
        #expect(Presenting.display(among: displays, meet: CGRect(x: 0, y: 34, width: 1728, height: 992)) == 4)
        #expect(Presenting.display(among: displays, meet: CGRect(x: 1728, y: 25, width: 1920, height: 1055)) == 1)
        // Mostly on the external one.
        #expect(Presenting.display(among: displays, meet: CGRect(x: 1600, y: 100, width: 1200, height: 800)) == 1)
    }

    @Test func `the only display is the presented one also with Meet on it`() {
        let one = displays.filter { $0.key == 1 }
        #expect(Presenting.display(among: one, meet: CGRect(x: 0, y: 34, width: 1728, height: 992)) == 1)
        #expect(Presenting.display(among: one, meet: nil) == 1)
        #expect(Presenting.display(among: [:], meet: nil) == nil)
    }

    @Test func `three displays give the largest without Meet and an unknown Meet window gives the main one`() {
        var three = displays
        three[5] = CGRect(x: -2560, y: 0, width: 2560, height: 1440)
        #expect(Presenting.display(among: three, meet: CGRect(x: 0, y: 34, width: 1728, height: 992)) == 5)
        #expect(Presenting.display(among: displays, meet: nil) == 1)
        #expect(Presenting.display(among: displays, meet: CGRect(x: 9000, y: 9000, width: 10, height: 10)) == 1)
    }

    @Test func `a call whose tab moves to a new window gives the external display while it is presented`() {
        let home = CallWindow(id: 40, title: "Google Meet", bundle: chrome, matches: true, area: 1728 * 992)
        let call = CallWindow(
            id: 41, title: "Meet - Design review/Quarterly goals", bundle: chrome, matches: true, area: 1728 * 992)
        let left = CallWindow(id: 41, title: "Team handbook", bundle: chrome, matches: false, area: 1728 * 992)
        let moved = CallWindow(
            id: 42, title: "Meet - Design review/Quarterly goals", bundle: chrome, matches: true, area: 1728 * 960)
        let frames: [UInt32: CGRect] = [
            40: CGRect(x: 0, y: 33, width: 1728, height: 992), 42: CGRect(x: 0, y: 65, width: 1728, height: 960),
        ]
        let readings = [
            snapshot(home, call), snapshot(home, call), snapshot(home, call), snapshot(home, call), snapshot(home, left, moved),
            snapshot(home, left, moved, bar), snapshot(home, left, bar), snapshot(home, left, moved), snapshot(home, left, moved),
        ]
        var detector = CallDetector(mode: .automatic)
        var presenting = Presenting()
        var recorded: [UInt32?] = []
        var shown: [CGDirectDisplayID?] = []
        for (index, reading) in readings.enumerated() {
            _ = detector.observe(reading, at: Date(timeIntervalSinceReferenceDate: Double(index) * 2))
            _ = presenting.observe(reading)
            recorded.append(detector.recordedWindow)
            shown.append(presenting.share == .screen
                ? Presenting.display(among: displays, meet: detector.recordedWindow.flatMap { frames[$0] }) : nil)
        }
        #expect(recorded == [nil, nil, nil, 41, 42, 42, 42, 42, 42])
        #expect(shown == [nil, nil, nil, nil, nil, 4, 4, 4, nil])
    }

    // MARK: What goes into the video

    enum Step {
        /// A reading of the system with this bar, without one, or that failed.
        case bar(UInt32, Presenting.Share), noBar, failed
        /// The system log says that a capture started or ended, between two readings.
        case log(Capture)
        case switched, refused
    }

    /// What goes into the video after each step, with `meet` recorded and display 1 as the guess.
    func sources(_ steps: Step...) -> [PresentedSource?] {
        var presenting = Presenting()
        var capture = Capture()
        return steps.map { step in
            switch step {
            case .bar(let id, let share):
                let title = "meet.google.com is sharing \(share == .screen ? "your screen" : "a window")."
                let bar = CallWindow(id: id, title: title, bundle: chrome, matches: true, role: .sharingBar)
                _ = presenting.observe(snapshot(meet, bar))
            case .noBar: _ = presenting.observe(snapshot(meet))
            case .failed: _ = presenting.observe(nil)
            case .log(let new): capture = new
            case .switched:
                presenting.logSwitched()
                capture = Capture()
            case .refused: presenting.refuse()
            }
            if presenting.share == .screen, presenting.guess == nil { presenting.guess = 1 }
            return presenting.source(capture, meet: meet.id)
        }
    }

    let window = Capture(live: [.window(12)])
    let another = Capture(live: [.window(13)])
    let display = Capture(live: [.display(4)])
    let nothing = Capture(why: .stopped)

    @Test func `a window or a display goes into the video only with the bar and a proof that agrees with it`() {
        let cases: [(Presenting.Share, Capture, PresentedSource?)] = [
            (.other, window, .window(12)), (.screen, window, nil),
            (.other, display, .display(4)), (.screen, display, .display(4)),
            (.other, Capture(live: [.window(meet.id)]), nil),
            // The guess, only when the log says nothing: a capture of an earlier share that ended is nothing.
            (.screen, Capture(), .display(1)), (.other, Capture(), nil),
            (.screen, nothing, .display(1)), (.other, nothing, nil),
            (.screen, Capture(why: .lostLines), .display(1)),
            (.screen, Capture(next: .display(4)), nil), (.screen, Capture(why: .filterClosed, next: .window(13)), nil),
            (.screen, Capture(live: [nil], why: .unreadable), nil), (.other, Capture(live: [nil], why: .unreadable), nil),
            (.screen, Capture(live: [.display(4), .window(12)], why: .several), nil),
            (.other, Capture(live: [.window(12), .window(13)], why: .several), nil),
            (.other, Capture(live: [.window(12)], why: .unattributed), nil),
        ]
        for (share, capture, expected) in cases {
            #expect(sources(.log(capture), .noBar, .bar(90, share)) == [nil, nil, expected], "\(share) \(capture)")
        }
    }

    @Test func `a share has one window and it can come back but no other one enters until the next bar`() {
        #expect(
            sources(
                .bar(90, .other), .log(window), .log(nothing), .log(window), .bar(90, .other), .log(another), .bar(90, .other),
                .noBar, .bar(90, .other), .log(window), .bar(91, .other), .log(another))
                == [
                    nil, .window(12), nil, .window(12), .window(12), nil, nil,
                    nil, nil, .window(12), .window(12), nil,
                ])
        #expect(sources(.log(window), .bar(90, .other), .log(another), .bar(91, .other)) == [nil, .window(12), nil, .window(13)])
    }

    @Test(arguments: [
        Capture(live: [.window(12), .window(13)], why: .several), Capture(live: [.window(12)], why: .unattributed, next: .window(13)),
        Capture(live: [nil], why: .unreadable),
    ])
    func `a doubt between two readings keeps every window out until the next bar`(doubt: Capture) {
        #expect(
            sources(
                .log(window), .bar(90, .other), .log(doubt), .log(window), .bar(90, .other), .log(another), .bar(90, .other),
                .bar(91, .other)) == [nil, .window(12), nil, nil, nil, nil, nil, .window(13)])
        // Before any proof, also with a screen: the capture that is left may be another site's.
        #expect(sources(.bar(90, .other), .log(doubt), .log(window)) == [nil, nil, nil])
        #expect(sources(.bar(90, .screen), .log(doubt), .log(display), .log(nothing)) == [.display(1), nil, nil, nil])
    }

    @Test func `a proven display stays while it is still captured and is never replaced in its share`() {
        let left = Capture(live: [.display(4)], why: .several)
        #expect(
            sources(
                .bar(90, .screen), .log(display), .log(Capture(live: [.display(4), .window(12)], why: .several)), .log(left),
                .bar(90, .screen), .log(nothing), .log(Capture(live: [.display(5)])), .noBar, .noBar, .bar(91, .screen))
                == [.display(1), .display(4), .display(4), .display(4), .display(4), nil, nil, nil, nil, .display(5)])
    }

    @Test func `another bar is another share also without a reading between the two`() {
        var presenting = Presenting()
        var next = bar
        next.id = 91
        var changes: [Bool] = []
        for (shown, guess) in [(bar, nil), (bar, 4), (next, nil)] as [(CallWindow, CGDirectDisplayID?)] {
            changes.append(presenting.observe(snapshot(meet, shown)))
            #expect(presenting.share == .screen && presenting.guess == guess)
            presenting.guess = 4
        }
        #expect(changes == [true, false, true])
        // A window was proven for the first bar and the log says nothing for the second.
        #expect(sources(.log(window), .bar(90, .other), .log(nothing), .bar(91, .screen)) == [nil, .window(12), nil, .display(1)])
    }

    @Test func `two failed readings give the video back to Meet and the same bar is still the same share`() {
        #expect(
            sources(.log(window), .bar(90, .other), .failed, .bar(90, .other), .failed, .failed, .failed)
                == [nil, .window(12), .window(12), .window(12), .window(12), nil, nil])
        #expect(sources(.bar(90, .screen), .failed, .noBar) == [.display(1), .display(1), nil])
        #expect(
            sources(.log(window), .bar(90, .other), .failed, .failed, .log(another), .bar(90, .other), .log(window))
                == [nil, .window(12), .window(12), nil, nil, nil, .window(12)])
    }

    @Test func `without a recording the log is no longer read after two failed readings`() {
        func reads(_ failed: Int, recording: Bool = false, inCall: Bool = true, on: Bool = true) -> Bool {
            RecordingController.readsLog(recordsDisplay: on, recording: recording, inCall: inCall, failedReadings: failed)
        }
        #expect([0, 1, 2, 3].map { reads($0) } == [true, true, false, false])
        #expect(reads(9, recording: true, inCall: false))
        #expect(!reads(0, inCall: false) && !reads(0, recording: true, on: false))
    }

    @Test func `the switch turned off and on forgets a window and keeps a proven display only for the same bar`() {
        #expect(
            sources(
                .log(window), .bar(90, .other), .switched, .switched, .bar(90, .other), .log(window), .bar(91, .other))
                == [nil, .window(12), nil, nil, nil, nil, .window(12)])
        #expect(
            sources(.log(display), .bar(90, .screen), .switched, .switched, .bar(90, .screen), .bar(91, .screen))
                == [nil, .display(4), .display(4), .display(4), .display(4), .display(1)])
        // Turned on during a share, what starts to be captured then may not be Meet's.
        #expect(sources(.bar(90, .other), .switched, .log(window)) == [nil, nil, nil])
        #expect(sources(.bar(90, .screen), .switched, .log(window), .log(nothing)) == [.display(1), .display(1), nil, nil])
        // Turned on before it, nothing changes.
        #expect(sources(.switched, .noBar, .log(window), .bar(90, .other)) == [nil, nil, nil, .window(12)])
    }

    @Test func `a capture stopped by the user from the menu of macOS stays off until the next bar`() {
        #expect(
            sources(.log(display), .bar(90, .screen), .refused, .switched, .bar(90, .screen), .bar(91, .screen), .log(display))
                == [nil, .display(4), nil, nil, nil, .display(1), .display(4)])
        #expect(Recorder.isUserStop(SCStreamError(.userStopped)))
        #expect(!Recorder.isUserStop(SCStreamError(.systemStoppedStream)) && !Recorder.isUserStop(CocoaError(.userCancelled)))
    }

    @Test func `a paused window gives the video back to Meet and starts a second stretch`() {
        #expect(Recorder.isPaused(.suspended, .window(12)) && Recorder.isPaused(.blank, .window(12)))
        #expect(!Recorder.isPaused(.complete, .window(12)) && !Recorder.isPaused(.idle, .window(12)))
        #expect(!Recorder.isPaused(.suspended, .display(4)))
        var source = VideoSource()
        #expect(taken([(.window, 0), (.display, 1), (.window, 2)], by: &source) == [0, 1])
        source.endDisplay()
        #expect(taken([(.window, 3), (.display, 9)], by: &source) == [3, 9])
        #expect(source.presented(until: 10) == [.init(startS: 1, endS: 3), .init(startS: 9, endS: 10)])
    }

    // MARK: The video

    /// The times of `frames` that go into the video.
    func taken(_ frames: [(FramesManifest.Source, Double)], by source: inout VideoSource) -> [Double] {
        frames.compactMap { source.takes($0.0, at: $0.1) ? $0.1 : nil }
    }

    @Test func `the video shows the presented screen from its first frame to the end of the share`() {
        var source = VideoSource()
        #expect(taken([(.window, 0), (.window, 1), (.display, 2), (.window, 3), (.display, 4)], by: &source) == [0, 1, 2, 4])
        source.endDisplay()
        #expect(taken([(.window, 5), (.window, 6), (.display, 7), (.window, 8)], by: &source) == [5, 6, 7])
        #expect(source.presented(until: 9) == [.init(startS: 2, endS: 5), .init(startS: 7, endS: 9)])
    }

    @Test func `after a share the Meet window is owed a frame until one goes into the video`() {
        var source = VideoSource()
        source.endDisplay()
        #expect(!source.owesWindow)
        #expect(taken([(.window, 0), (.display, 1)], by: &source) == [0, 1])
        source.endDisplay()
        #expect(source.owesWindow && source.showsDisplay)
        // Refused by the writer, or not later than the last frame.
        #expect(taken([(.window, 1)], by: &source).isEmpty && source.owesWindow)
        #expect(taken([(.window, 4), (.window, 5)], by: &source) == [4, 5] && !source.owesWindow)
        #expect(source.presented(until: 6) == [.init(startS: 1, endS: 4)])
    }

    @Test func `a stretch that rounds to nothing is left out`() {
        var source = VideoSource()
        #expect(taken([(.display, 12.01)], by: &source) == [12.01])
        source.endDisplay()
        #expect(taken([(.window, 12.04), (.display, 20.04)], by: &source) == [12.04, 20.04])
        source.endDisplay()
        #expect(taken([(.window, 20.06)], by: &source) == [20.06])
        #expect(source.presented(until: 30) == [.init(startS: 20, endS: 20.1)])
    }

    @Test func `a frame not later than the last one is left out`() {
        var source = VideoSource()
        #expect(taken([(.window, 3), (.display, 3)], by: &source) == [3])
        #expect(!source.showsDisplay)
        #expect(taken([(.display, 3.1), (.display, 2)], by: &source) == [3.1])
    }

    @Test func `a video without a share has no presented stretches`() {
        var source = VideoSource()
        #expect(taken([(.window, 0)], by: &source) == [0])
        source.endDisplay()
        #expect(source.presented(until: 5).isEmpty)
    }

    /// A flat grey frame; `tagged` ones carry the colour attachments ScreenCaptureKit writes.
    private func frame(_ luma: UInt8, tagged: Bool) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        #expect(CVPixelBufferCreate(
            nil, 640, 360, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &made) == kCVReturnSuccess)
        let buffer = try #require(made)
        CVPixelBufferLockBaseAddress(buffer, [])
        for (plane, value) in [(0, luma), (1, UInt8(128))] {
            memset(
                CVPixelBufferGetBaseAddressOfPlane(buffer, plane)!, Int32(value),
                CVPixelBufferGetBytesPerRowOfPlane(buffer, plane) * CVPixelBufferGetHeightOfPlane(buffer, plane))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        if tagged {
            CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
            CVBufferSetAttachment(
                buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_sRGB, .shouldPropagate)
        }
        return buffer
    }

    @Test func `one file takes the window then the presented screen then the window again`() async throws {
        let dir = try temporaryDirectory()
        defer { cleanup(dir) }
        let url = dir.appendingPathComponent("call.mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: 640, AVVideoHeightKey: 360,
        ])
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let window = try frame(60, tagged: true)
        let display = try frame(200, tagged: false)
        for tenth in 0..<30 {
            let deadline = Date().addingTimeInterval(10)
            while !input.isReadyForMoreMediaData, Date() < deadline { try await Task.sleep(for: .milliseconds(5)) }
            try #require(input.isReadyForMoreMediaData, "\(String(describing: writer.error))")
            let shown = (10..<20).contains(tenth) ? display : window
            let sample = try #require(Recorder.sample(shown, at: CMTime(value: Int64(tenth), timescale: 10)))
            try #require(input.append(sample), "\(String(describing: writer.error))")
        }
        input.markAsFinished()
        await writer.finishWriting()
        #expect(writer.status == .completed)

        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        var brightness: [Int] = []
        for seconds in [0.5, 1.5, 2.5] {
            let image = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
            var pixel = [UInt8](repeating: 0, count: 4)
            let context = try #require(CGContext(
                data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            brightness.append(Int(pixel[0]))
        }
        #expect(brightness[1] > brightness[0] + 80)
        #expect(abs(brightness[2] - brightness[0]) < 20)
    }
}
