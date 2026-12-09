import Foundation

/// Who speaks when, from the 100 ms levels of the two tracks. The call track holds only the others; the mic holds
/// the user plus, with the Mac's speakers, some of the call coming back ("bleed"). The bleed gain is estimated where
/// the call is active, and the mic counts as "me" only above that bleed. With headphones the bleed is about zero.
public struct VoiceActivity: Sendable, Equatable {
    public enum Who: String, Codable, Sendable {
        case me, others, both
    }

    public struct Segment: Codable, Sendable, Equatable {
        public var startS: Double
        public var endS: Double
        public var who: Who

        enum CodingKeys: String, CodingKey {
            case who
            case startS = "start_s"
            case endS = "end_s"
        }
    }

    public struct Tuning: Sendable, Equatable {
        /// dB above a track's noise floor for it to count as speech.
        public var speechAboveFloor = 10.0
        /// Absolute minimum level of speech, in dBFS.
        public var speechMinimum = -60.0
        /// The mic must pass the expected bleed by this many dB to be "me".
        public var marginOverBleed = 6.0
        /// Quantile of mic/call (linear) during call activity taken as the bleed gain: low, so the moments when
        /// the user talks over the others do not raise it.
        public var bleedQuantile = 0.3
        /// Call frames needed for a bleed estimate; fewer and the mix keeps the mic always on.
        public var minimumBleedFrames = 30
        /// Frames of the call envelope that can still bleed into the mic (latency and room tail).
        public var bleedLag = 2
        /// Gaps up to this many frames inside speech are filled, runs shorter than `minimumRun` are dropped.
        public var fillGap = 5
        public var minimumRun = 3

        public init() {}
    }

    public var interval: Double
    public var callFloorDB: Double
    public var micFloorDB: Double
    /// nil when there was too little call activity to measure it.
    public var bleedGainDB: Double?
    public var bleedFrames: Int
    /// Per frame: the user speaking (the gate of the mic in the whisper mix).
    public var me: [Bool]
    public var others: [Bool]
    public var segments: [Segment]

    /// When false the bleed is unknown: the whisper mix keeps the mic always on, and "me" needs the mic to beat the
    /// call itself, so attribution errs towards "others".
    public var reliable: Bool { bleedGainDB != nil }

    public static func analyze(call: [Double?], mic: [Double?], interval: Double = Settings.levelInterval, tuning: Tuning = Tuning()) -> VoiceActivity {
        let count = max(call.count, mic.count)
        let callDB = (0..<count).map { $0 < call.count ? call[$0] ?? LevelTrack.silence : LevelTrack.silence }
        let micDB = (0..<count).map { $0 < mic.count ? mic[$0] ?? LevelTrack.silence : LevelTrack.silence }
        let callFloor = quantile(call.compactMap { $0 }, 0.1) ?? LevelTrack.silence
        let micFloor = quantile(mic.compactMap { $0 }, 0.1) ?? LevelTrack.silence

        let callThreshold = max(callFloor + tuning.speechAboveFloor, tuning.speechMinimum)
        let micThreshold = max(micFloor + tuning.speechAboveFloor, tuning.speechMinimum)
        var others = callDB.map { $0 > callThreshold }

        // The call's envelope over the last few frames: what can be coming back through the speakers now.
        let envelope = (0..<count).map { i in
            callDB[max(0, i - tuning.bleedLag)...i].max() ?? LevelTrack.silence
        }
        var ratios: [Double] = []
        for i in 0..<count where others[i] && callDB[i] > callThreshold + 5 {
            ratios.append(linear(micDB[i]) / linear(envelope[i]))
        }
        let gain = ratios.count >= tuning.minimumBleedFrames ? quantile(ratios, tuning.bleedQuantile) : nil

        let margin = linear(tuning.marginOverBleed)
        var me = (0..<count).map { i in
            guard micDB[i] > micThreshold else { return false }
            // Unknown bleed: the mic must beat the call itself.
            let expected = (gain ?? 1) * linear(envelope[i])
            return linear(micDB[i]) > expected * margin
        }
        others = smooth(others, tuning)
        me = smooth(me, tuning)

        return VoiceActivity(
            interval: interval, callFloorDB: callFloor.rounded(1), micFloorDB: micFloor.rounded(1),
            bleedGainDB: gain.map { (20 * log10(max($0, 1e-6))).rounded(1) }, bleedFrames: ratios.count,
            me: me, others: others, segments: segments(me: me, others: others, interval: interval))
    }

    static func linear(_ db: Double) -> Double { pow(10, db / 20) }

    static func quantile(_ values: [Double], _ q: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        return sorted[min(sorted.count - 1, max(0, Int((Double(sorted.count - 1) * q).rounded())))]
    }

    /// Fills short gaps, then drops short runs.
    static func smooth(_ flags: [Bool], _ tuning: Tuning) -> [Bool] {
        var result = flags
        var lastOn: Int?
        for i in result.indices where result[i] {
            if let last = lastOn, i - last > 1, i - last - 1 <= tuning.fillGap {
                for j in (last + 1)..<i { result[j] = true }
            }
            lastOn = i
        }
        var i = 0
        while i < result.count {
            guard result[i] else {
                i += 1
                continue
            }
            var end = i
            while end < result.count, result[end] { end += 1 }
            if end - i < tuning.minimumRun { for j in i..<end { result[j] = false } }
            i = end
        }
        return result
    }

    static func segments(me: [Bool], others: [Bool], interval: Double) -> [Segment] {
        var result: [Segment] = []
        var current: (who: Who, start: Int)?
        for i in 0...me.count {
            let who: Who? = i == me.count ? nil : me[i] && others[i] ? .both : me[i] ? .me : others[i] ? .others : nil
            if who != current?.who {
                if let current {
                    result.append(Segment(
                        startS: (Double(current.start) * interval).rounded(2), endS: (Double(i) * interval).rounded(2), who: current.who))
                }
                current = who.map { ($0, i) }
            }
        }
        return result
    }
}

/// `voice-activity.json`, in the shape fixed by docs/contracts.md. Floors and bleed frames go to the event log.
public struct VoiceActivityFile: Codable, Sendable, Equatable {
    public var version = 1
    public var bleedGainDB: Double?
    public var segments: [VoiceActivity.Segment]

    public init(_ activity: VoiceActivity) {
        bleedGainDB = activity.bleedGainDB
        segments = activity.segments
    }

    enum CodingKeys: String, CodingKey {
        case version, segments
        case bleedGainDB = "bleed_gain_db"
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(bleedGainDB, forKey: .bleedGainDB)
        try c.encode(segments, forKey: .segments)
    }
}
