@preconcurrency import AVFoundation
import Foundation

/// `audio-16k.wav` for whisper: mono 16 kHz 16-bit PCM = call + mic × gate("me"), read from the two audio tracks of
/// `call.mp4` (call first, then mic). Each track is decoded and resampled on its own and mixed into the file in place,
/// so a long call never sits whole in memory.
public enum WhisperAudio {
    public enum Failure: Error, CustomStringConvertible {
        case noAudioTracks
        case reader(String)

        public var description: String {
            switch self {
            case .noAudioTracks: "call.mp4 has no audio track"
            case .reader(let message): "reading call.mp4: \(message)"
            }
        }
    }

    /// `gate`: one flag per `gateInterval` of the mic ("me"); nil keeps the mic always on. Returns the seconds written.
    @discardableResult
    public static func export(
        video: URL, to output: URL, gate: [Bool]?, gateInterval: Double = Settings.levelInterval
    ) async throws -> Double {
        let asset = AVURLAsset(url: video)
        let tracks = try await asset.loadTracks(withMediaType: .audio).sorted { $0.trackID < $1.trackID }
        guard let call = tracks.first else { throw Failure.noAudioTracks }
        let wav = try WAVFile(url: output, sampleRate: Int(Settings.whisperSampleRate))
        defer { wav.close() }
        try await mix(asset: asset, track: call, into: wav, gate: nil, gateInterval: gateInterval)
        if tracks.count > 1 {
            try await mix(asset: asset, track: tracks[1], into: wav, gate: gate, gateInterval: gateInterval)
        }
        try wav.finalize()
        return Double(wav.sampleCount) / Settings.whisperSampleRate
    }

    private static func mix(asset: AVAsset, track: AVAssetTrack, into wav: WAVFile, gate: [Bool]?, gateInterval: Double) async throws {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
            AVNumberOfChannelsKey: 1,
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw Failure.reader(reader.error.map { "\($0)" } ?? "startReading failed") }

        let outRate = Settings.whisperSampleRate
        let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: outRate, channels: 1, interleaved: false)!
        var converter: AVAudioConverter?
        var inFormat: AVAudioFormat?
        var inputPosition = 0  // input frames fed so far, at the input rate
        var outputPosition: Int?  // where the converter's next output sample lands in the WAV
        var gain: Float = gate == nil ? 1 : 0
        let ramp: Float = 1 / Float(outRate * 0.01)

        func emit(_ buffer: AVAudioPCMBuffer) throws {
            guard let start = outputPosition, buffer.frameLength > 0, let data = buffer.floatChannelData?[0] else { return }
            var samples = Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
            if let gate {
                for i in samples.indices {
                    let index = Int(Double(start + i) / outRate / gateInterval)
                    let target: Float = index < gate.count && gate[index] ? 1 : 0
                    gain += max(-ramp, min(ramp, target - gain))
                    samples[i] *= gain
                }
            }
            try wav.add(samples, at: start)
            outputPosition = start + samples.count
        }

        func convert(_ input: AVAudioPCMBuffer?, converter: AVAudioConverter) throws {
            let capacity = AVAudioFrameCount(Double(input?.frameLength ?? 0) * outRate / converter.inputFormat.sampleRate) + 1024
            let given = Flag()
            while true {
                let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity)!
                var error: NSError?
                let status = converter.convert(to: out, error: &error) { _, inputStatus in
                    if let input, !given.value {
                        given.value = true
                        inputStatus.pointee = .haveData
                        return input
                    }
                    inputStatus.pointee = input == nil ? .endOfStream : .noDataNow
                    return nil
                }
                if let error { throw Failure.reader("converter: \(error.localizedDescription)") }
                try emit(out)
                if status != .haveData || out.frameLength == 0 { break }
            }
        }

        while let sample = output.copyNextSampleBuffer() {
            guard sample.numSamples > 0, let asbd = sample.formatDescription?.audioStreamBasicDescription else { continue }
            if converter == nil {
                let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: asbd.mSampleRate, channels: 1, interleaved: false)!
                inFormat = format
                converter = AVAudioConverter(from: format, to: outFormat)
                let pts = max(0, sample.presentationTimeStamp.seconds)
                inputPosition = Int((pts * asbd.mSampleRate).rounded())
                outputPosition = Int((pts * outRate).rounded())
            }
            guard let converter, let inFormat else { break }
            // Gaps in the track become silence so both tracks stay on the video's clock; overlaps are dropped.
            let expected = Int((max(0, sample.presentationTimeStamp.seconds) * inFormat.sampleRate).rounded())
            var skip = 0
            if expected > inputPosition + Int(inFormat.sampleRate * 0.01) {
                let gap = expected - inputPosition
                let silence = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: AVAudioFrameCount(gap))!
                silence.frameLength = AVAudioFrameCount(gap)
                memset(silence.floatChannelData![0], 0, gap * MemoryLayout<Float>.size)
                try convert(silence, converter: converter)
                inputPosition = expected
            } else if expected < inputPosition {
                skip = inputPosition - expected
            }
            let frames = sample.numSamples
            guard skip < frames else { continue }
            let buffer = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: AVAudioFrameCount(frames))!
            buffer.frameLength = AVAudioFrameCount(frames - skip)
            try sample.withAudioBufferList { list, _ in
                guard let source = list.first?.mData?.assumingMemoryBound(to: Float.self) else {
                    throw Failure.reader("empty audio buffer")
                }
                buffer.floatChannelData![0].update(from: source + skip, count: frames - skip)
            }
            try convert(buffer, converter: converter)
            inputPosition += frames - skip
        }
        if let converter { try convert(nil, converter: converter) }
        if reader.status == .failed { throw Failure.reader(reader.error.map { "\($0)" } ?? "failed") }
    }
}

/// Whether the converter already took the one input buffer of this call.
private final class Flag: @unchecked Sendable {
    var value = false
}

/// A 16-bit mono WAV that samples can be mixed into at any position.
final class WAVFile {
    private let handle: FileHandle
    private let sampleRate: Int
    private(set) var sampleCount = 0
    private static let headerSize: UInt64 = 44

    init(url: URL, sampleRate: Int) throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forUpdating: url)
        self.sampleRate = sampleRate
        try handle.write(contentsOf: header(dataBytes: 0))
    }

    /// Adds `samples` (-1...1) to what is already at `position`, clamping the sum.
    func add(_ samples: [Float], at position: Int) throws {
        guard !samples.isEmpty, position >= 0 else { return }
        let overlap = max(0, min(samples.count, sampleCount - position))
        var existing = [Int16](repeating: 0, count: overlap)
        if overlap > 0 {
            try handle.seek(toOffset: Self.headerSize + UInt64(position) * 2)
            let data = try handle.read(upToCount: overlap * 2) ?? Data()
            data.withUnsafeBytes { raw in
                for i in 0..<min(overlap, data.count / 2) { existing[i] = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self)) }
            }
        }
        if position > sampleCount {
            try handle.seek(toOffset: Self.headerSize + UInt64(sampleCount) * 2)
            try handle.write(contentsOf: Data(count: (position - sampleCount) * 2))
        }
        var out = Data(count: samples.count * 2)
        out.withUnsafeMutableBytes { raw in
            for (i, sample) in samples.enumerated() {
                let base = i < overlap ? Float(existing[i]) / 32768 : 0
                let value = Int16(max(-32768, min(32767, ((base + sample) * 32768).rounded())))
                raw.storeBytes(of: value.littleEndian, toByteOffset: i * 2, as: Int16.self)
            }
        }
        try handle.seek(toOffset: Self.headerSize + UInt64(position) * 2)
        try handle.write(contentsOf: out)
        sampleCount = max(sampleCount, position + samples.count)
    }

    func finalize() throws {
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: header(dataBytes: sampleCount * 2))
        try handle.synchronize()
    }

    func close() {
        try? handle.close()
    }

    private func header(dataBytes: Int) -> Data {
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8))
        append(UInt32(36 + dataBytes))
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        append(UInt32(16))
        append(UInt16(1))  // PCM
        append(UInt16(1))  // mono
        append(UInt32(sampleRate))
        append(UInt32(sampleRate * 2))
        append(UInt16(2))
        append(UInt16(16))
        data.append(contentsOf: Array("data".utf8))
        append(UInt32(dataBytes))
        return data
    }
}
