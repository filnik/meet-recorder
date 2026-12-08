import Foundation

/// RMS in dBFS every 100 ms of one track, indexed by time from the first video frame.
public struct LevelTrack: Sendable, Equatable {
    public static let silence = -120.0

    public let interval: Double
    /// `values[i]` covers `[i * interval, (i + 1) * interval)`; nil where no samples arrived.
    public private(set) var values: [Double?] = []
    /// The last complete bucket, for the live meters.
    public private(set) var latest = LevelTrack.silence

    private var sumSquares = 0.0
    private var count = 0
    private var bucketIndex: Int?
    private var samplesPerBucket = 4800

    public init(interval: Double = Settings.levelInterval) {
        self.interval = interval
    }

    /// Adds mono samples (already averaged across channels, in -1...1) that start at `seconds` from the first frame.
    public mutating func add(_ samples: UnsafeBufferPointer<Float>, at seconds: Double, sampleRate: Double) {
        samplesPerBucket = max(1, Int((sampleRate * interval).rounded()))
        for (offset, sample) in samples.enumerated() {
            if count == 0 {
                // The epsilon keeps 0.6 / 0.1 = 5.999… in bucket 6.
                bucketIndex = max(0, Int(((seconds + Double(offset) / sampleRate) / interval + 1e-6).rounded(.down)))
            }
            sumSquares += Double(sample) * Double(sample)
            count += 1
            if count >= samplesPerBucket { close() }
        }
    }

    public mutating func add(_ samples: [Float], at seconds: Double, sampleRate: Double) {
        samples.withUnsafeBufferPointer { add($0, at: seconds, sampleRate: sampleRate) }
    }

    /// Closes the bucket in progress (at stop).
    public mutating func flush() {
        if count > 0 { close() }
    }

    private mutating func close() {
        let mean = sumSquares / Double(max(count, 1))
        let db = mean > 1e-12 ? max(Self.silence, 10 * log10(mean)) : Self.silence
        let rounded = db.rounded(1)
        if let index = bucketIndex {
            if values.count <= index { values.append(contentsOf: Array(repeating: nil, count: index + 1 - values.count)) }
            values[index] = rounded
        }
        latest = rounded
        sumSquares = 0
        count = 0
        bucketIndex = nil
    }

    public init(values: [Double?], interval: Double = Settings.levelInterval) {
        self.interval = interval
        self.values = values
    }
}

/// `levels.json`, in the shape fixed by docs/contracts.md: dBFS per 100 ms, -120 where silent or missing.
public struct LevelsFile: Codable, Sendable, Equatable {
    public var version = 1
    public var intervalS: Double
    public var callDB: [Double]
    public var micDB: [Double]

    public init(intervalS: Double = Settings.levelInterval, callDB: [Double], micDB: [Double]) {
        self.intervalS = intervalS
        self.callDB = callDB
        self.micDB = micDB
    }

    public init(call: LevelTrack, mic: LevelTrack) {
        self.init(
            intervalS: call.interval, callDB: call.values.map { $0 ?? LevelTrack.silence },
            micDB: mic.values.map { $0 ?? LevelTrack.silence })
    }

    enum CodingKeys: String, CodingKey {
        case version
        case intervalS = "interval_s"
        case callDB = "call_db"
        case micDB = "mic_db"
    }
}
