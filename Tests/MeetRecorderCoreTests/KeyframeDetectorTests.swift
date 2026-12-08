import Testing
@testable import MeetRecorderCore

/// Synthetic 160×96 frames (20×12 blocks of 8 px): a slide area on the left and a webcam tile on the right.
struct KeyframeDetectorTests {
    static let width = 160
    static let height = 96

    /// The webcam: the top right quarter of the frame, a quarter of the area.
    static func inWebcam(_ x: Int, _ y: Int) -> Bool { x >= 80 && y < 48 }

    /// A frame whose slide area shows `slide` (a pattern number) and whose webcam is fresh noise when `noise` is given.
    static func frame(slide: Int, noise: inout LCG?) -> LumaFrame {
        var frame = LumaFrame(width: width, height: height, value: 0)
        for y in 0..<height {
            for x in 0..<width {
                if inWebcam(x, y) {
                    if var generator = noise {
                        frame[x, y] = UInt8.random(in: 0...255, using: &generator)
                        noise = generator
                    } else {
                        frame[x, y] = 90
                    }
                } else {
                    // Text-like stripes whose position depends on the slide.
                    frame[x, y] = (y + slide * 5) % 12 < 4 ? 30 : 220
                }
            }
        }
        return frame
    }

    /// Feeds a frame every half second; `slide(t)` says which slide shows at t. Returns the kept (t, reason).
    func run(
        _ detector: inout KeyframeDetector, from: Double = 0, to: Double, webcam: Bool = true, visible: (Double) -> Bool = { _ in true },
        slide: (Double) -> Int
    ) -> [(Double, KeyframeDetector.Reason)] {
        var noise: LCG? = webcam ? LCG(seed: 42) : nil
        var kept: [(Double, KeyframeDetector.Reason)] = []
        for step in Int(from * 2)...Int(to * 2) {
            let t = Double(step) / 2
            let frame = Self.frame(slide: slide(t), noise: &noise)
            if let decision = detector.observe(frame, at: t, visible: visible(t)) { kept.append((t, decision.reason)) }
        }
        return kept
    }

    @Test func `a moving webcam alone never fires after the first frame`() {
        var detector = KeyframeDetector()
        let kept = run(&detector, to: 50) { _ in 0 }
        #expect(kept.map(\.0) == [0])
        #expect(kept.first?.1 == .first)
    }

    @Test func `a slide change fires once when it settles while the webcam keeps moving`() {
        var detector = KeyframeDetector()
        let kept = run(&detector, to: 40) { $0 < 20 ? 0 : 1 }
        #expect(kept.map(\.0) == [0, 20.5])
        #expect(kept.last?.1 == .change)
    }

    @Test func `slides changing every second give at most one frame every three seconds`() {
        var detector = KeyframeDetector()
        let kept = run(&detector, to: 30) { t in t < 10 ? 0 : Int(t) }
        let changes = kept.filter { $0.1 == .change }.map(\.0)
        #expect(!changes.isEmpty)
        for (a, b) in zip(changes, changes.dropFirst()) { #expect(b - a >= 3) }
    }

    @Test func `a still picture gets one frame every sixty seconds`() {
        var detector = KeyframeDetector()
        let kept = run(&detector, to: 130, webcam: false) { _ in 0 }
        #expect(kept.map(\.0) == [0, 60, 120])
        #expect(kept.dropFirst().allSatisfy { $0.1 == .periodic })
    }

    @Test func `frames while Meet is not visible are skipped and a change seen on return is kept`() {
        var detector = KeyframeDetector()
        let kept = run(&detector, to: 40, visible: { !(10..<20).contains($0) }) { $0 < 12 ? 0 : 1 }
        #expect(kept.allSatisfy { !(10..<20).contains($0.0) })
        #expect(kept.map(\.1) == [.first, .change])
        #expect((kept.last?.0 ?? 0) >= 20)
    }

    @Test func `stops at the cap and says so`() {
        var tuning = KeyframeDetector.Tuning()
        tuning.cap = 3
        var detector = KeyframeDetector(tuning: tuning)
        let kept = run(&detector, to: 100) { t in Int(t / 5) }
        #expect(kept.count == 3)
        #expect(detector.capped)
    }
}
