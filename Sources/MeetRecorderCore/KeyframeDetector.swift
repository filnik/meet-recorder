import Foundation

/// A small grayscale picture (8-bit luma), what the keyframe detector compares.
public struct LumaFrame: Sendable, Equatable {
    public let width: Int
    public let height: Int
    public var pixels: [UInt8]

    public init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(pixels.count == width * height)
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    public init(width: Int, height: Int, value: UInt8) {
        self.init(width: width, height: height, pixels: Array(repeating: value, count: width * height))
    }

    public subscript(x: Int, y: Int) -> UInt8 {
        get { pixels[y * width + x] }
        set { pixels[y * width + x] = newValue }
    }
}

/// Picks the moments worth a still while recording: a large area of the window changes at once and then settles (a
/// slide, a shared screen), not a webcam moving. Blocks that keep changing (webcams, a playing video) are learnt as busy
/// and cannot make a jump. Feed it a frame every `sampleSeconds` even when the picture is still: a slide that settles
/// sends no new frame.
public struct KeyframeDetector: Sendable {
    public enum Reason: String, Sendable, Codable {
        case first, change, periodic
    }

    public struct Decision: Sendable, Equatable {
        public var reason: Reason
        /// Share of all blocks that differ from the last kept frame.
        public var changed: Double
    }

    public struct Tuning: Sendable, Equatable {
        public var blockSize = 8
        /// Mean absolute difference (0-255) above which a block counts as changed.
        public var blockThreshold = 10.0
        /// Share of all blocks that must change at once to count as a jump, and still differ from the last kept frame
        /// once settled.
        public var jumpShare = 0.3
        /// Share of the jumped blocks still changing at or below which the picture has settled.
        public var settleShare = 0.2
        /// A block whose moving average of "changed" reaches this is busy.
        public var busyLevel = 0.3
        public var busyAlpha = 0.1
        public var sampleSeconds = Settings.keyframeSampleSeconds
        public var minSeconds = Settings.keyframeMinSeconds
        public var periodicSeconds = Settings.keyframePeriodicSeconds
        public var cap = Settings.keyframeCap

        public init() {}
    }

    public let tuning: Tuning
    public private(set) var kept = 0
    public private(set) var capped = false
    public private(set) var jumps = 0

    private var reference: LumaFrame?
    private var previous: LumaFrame?
    private var lastSample: Double?
    private var lastKept: Double?
    private var activity: [Double] = []
    /// The blocks of the jump waiting to settle.
    private var pending: [Bool]?

    public init(tuning: Tuning = Tuning()) {
        self.tuning = tuning
    }

    /// Share of blocks busy right now, for the logs.
    public var busyShare: Double {
        activity.isEmpty ? 0 : Double(activity.filter { $0 >= tuning.busyLevel }.count) / Double(activity.count)
    }

    /// `visible`: false while Meet is not shown; those frames are skipped. Returns a decision when this frame is kept.
    public mutating func observe(_ frame: LumaFrame, at seconds: Double, visible: Bool = true) -> Decision? {
        guard visible else {
            previous = nil
            if let reference { pending = Array(repeating: true, count: blockCount(reference)) }
            return nil
        }
        if let last = lastSample, seconds - last < tuning.sampleSeconds { return nil }
        lastSample = seconds
        defer { previous = frame }

        guard let reference, reference.width == frame.width, reference.height == frame.height else {
            activity = Array(repeating: 0, count: blockCount(frame))
            pending = nil
            return keep(frame, at: seconds, reason: reference == nil ? .first : .change, changed: 1)
        }
        let total = Double(activity.count)
        let fromReference = changedBlocks(frame, reference)
        guard let previous, previous.width == frame.width, previous.height == frame.height else {
            return periodic(frame, at: seconds, changed: Double(fromReference.filter { $0 }.count) / total)
        }

        let busy = activity.map { $0 >= tuning.busyLevel }
        let changed = changedBlocks(frame, previous)
        for i in activity.indices { activity[i] += tuning.busyAlpha * ((changed[i] ? 1 : 0) - activity[i]) }
        let referenceShare = Double(fromReference.filter { $0 }.count) / total

        let jumped = zip(changed, busy).map { $0 && !$1 }
        if Double(jumped.filter { $0 }.count) / total >= tuning.jumpShare {
            jumps += 1
            pending = zip(pending ?? Array(repeating: false, count: jumped.count), jumped).map { $0 || $1 }
            return periodic(frame, at: seconds, changed: referenceShare)
        }

        if let mask = pending {
            let watched = zip(mask, busy).map { $0 && !$1 }
            let watchedCount = watched.filter { $0 }.count
            let moving = zip(watched, changed).filter { $0 && $1 }.count
            if watchedCount > 0, Double(moving) / Double(watchedCount) <= tuning.settleShare {
                let differs = Double(zip(watched, fromReference).filter { $0 && $1 }.count) / total
                if differs < tuning.jumpShare {
                    pending = nil
                } else if let last = lastKept, seconds - last < tuning.minSeconds {
                    return nil
                } else {
                    pending = nil
                    return keep(frame, at: seconds, reason: .change, changed: referenceShare)
                }
            }
        }
        return periodic(frame, at: seconds, changed: referenceShare)
    }

    private mutating func periodic(_ frame: LumaFrame, at seconds: Double, changed: Double) -> Decision? {
        guard let last = lastKept, seconds - last >= tuning.periodicSeconds else { return nil }
        return keep(frame, at: seconds, reason: .periodic, changed: changed)
    }

    private mutating func keep(_ frame: LumaFrame, at seconds: Double, reason: Reason, changed: Double) -> Decision? {
        guard kept < tuning.cap else {
            capped = true
            return nil
        }
        kept += 1
        lastKept = seconds
        reference = frame
        return Decision(reason: reason, changed: changed.rounded(3))
    }

    func blockCount(_ frame: LumaFrame) -> Int {
        let size = tuning.blockSize
        return ((frame.width + size - 1) / size) * ((frame.height + size - 1) / size)
    }

    /// One flag per block, row by row: whether its mean absolute difference passes `blockThreshold`.
    func changedBlocks(_ a: LumaFrame, _ b: LumaFrame) -> [Bool] {
        let size = tuning.blockSize
        let columns = (a.width + size - 1) / size
        let rows = (a.height + size - 1) / size
        var result = Array(repeating: false, count: columns * rows)
        a.pixels.withUnsafeBufferPointer { pa in
            b.pixels.withUnsafeBufferPointer { pb in
                for row in 0..<rows {
                    for column in 0..<columns {
                        var sum = 0
                        var count = 0
                        for y in (row * size)..<min(a.height, (row + 1) * size) {
                            let base = y * a.width
                            for x in (column * size)..<min(a.width, (column + 1) * size) {
                                sum += abs(Int(pa[base + x]) - Int(pb[base + x]))
                                count += 1
                            }
                        }
                        result[row * columns + column] = Double(sum) / Double(max(count, 1)) > tuning.blockThreshold
                    }
                }
            }
        }
        return result
    }
}
