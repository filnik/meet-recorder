@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import MeetRecorderCore

/// `audio-16k.wav` from a short synthetic `call.mp4`: a tone on the call for the first second, another on the mic for
/// the second one.
struct WhisperAudioTests {
    static let rate = 48000.0

    static func tone(_ frequency: Double, from: Double, to: Double, at start: Int, count: Int) -> [Float] {
        (start..<(start + count)).map { i in
            let t = Double(i) / rate
            return t >= from && t < to ? Float(0.5 * sin(2 * Double.pi * frequency * t)) : 0
        }
    }

    static func sampleBuffer(_ samples: [Float], at frame: Int) throws -> CMSampleBuffer {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil,
            formatDescriptionOut: &format)
        let bytes = samples.count * 4
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
            dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        _ = samples.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: bytes) }
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block!, formatDescription: format!, sampleCount: samples.count,
            presentationTimeStamp: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(rate)), packetDescriptions: nil,
            sampleBufferOut: &sample)
        return try #require(sample)
    }

    /// Two AAC mono tracks at 64 kbit/s, call then mic, as the recorder writes them.
    static func makeVideo(_ url: URL, seconds: Double = 2) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let aac: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64000,
        ]
        let inputs = [AVAssetWriterInput(mediaType: .audio, outputSettings: aac), AVAssetWriterInput(mediaType: .audio, outputSettings: aac)]
        inputs.forEach { writer.add($0) }
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let chunk = 4800
        for start in stride(from: 0, to: Int(seconds * rate), by: chunk) {
            let call = tone(440, from: 0, to: 1, at: start, count: chunk)
            let mic = tone(880, from: 1, to: 2, at: start, count: chunk)
            for (input, samples) in zip(inputs, [call, mic]) {
                var waited = 0
                while !input.isReadyForMoreMediaData, waited < 2000 {
                    try await Task.sleep(for: .milliseconds(1))
                    waited += 1
                }
                #expect(input.append(try sampleBuffer(samples, at: start)))
            }
        }
        inputs.forEach { $0.markAsFinished() }
        await writer.finishWriting()
        #expect(writer.status == .completed)
    }

    static func readWAV(_ url: URL) throws -> (rate: Int, channels: Int, bits: Int, samples: [Float]) {
        let data = try Data(contentsOf: url)
        func u32(_ offset: Int) -> Int { Int(data.subdata(in: offset..<(offset + 4)).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }) }
        func u16(_ offset: Int) -> Int { Int(data.subdata(in: offset..<(offset + 2)).withUnsafeBytes { $0.loadUnaligned(as: UInt16.self) }) }
        #expect(String(decoding: data.prefix(4), as: UTF8.self) == "RIFF")
        #expect(u32(40) == data.count - 44)
        let samples = data.dropFirst(44).withUnsafeBytes { raw in
            (0..<(raw.count / 2)).map { Float(raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self)) / 32768 }
        }
        return (u32(24), u16(22), u16(34), samples)
    }

    static func rms(_ samples: [Float], from: Double, to: Double) -> Float {
        let slice = samples[Int(from * 16000)..<min(samples.count, Int(to * 16000))]
        return sqrt(slice.reduce(0) { $0 + $1 * $1 } / Float(max(slice.count, 1)))
    }

    @Test func `the wav is mono sixteen kHz sixteen bit and holds the call and the mic when the gate is open`() async throws {
        let folder = try temporaryDirectory()
        defer { cleanup(folder) }
        let video = folder.appendingPathComponent("call.mp4")
        try await Self.makeVideo(video)
        let wav = folder.appendingPathComponent("audio-16k.wav")
        let seconds = try await WhisperAudio.export(video: video, to: wav, gate: nil)
        let file = try Self.readWAV(wav)
        #expect(file.rate == 16000 && file.channels == 1 && file.bits == 16)
        #expect(abs(seconds - 2) < 0.1)
        #expect(abs(Double(file.samples.count) / 16000 - 2) < 0.1)
        #expect(Self.rms(file.samples, from: 0.2, to: 0.8) > 0.25)
        #expect(Self.rms(file.samples, from: 1.2, to: 1.8) > 0.25)
    }

    @Test func `a closed gate keeps the mic out and the call in`() async throws {
        let folder = try temporaryDirectory()
        defer { cleanup(folder) }
        let video = folder.appendingPathComponent("call.mp4")
        try await Self.makeVideo(video)
        let wav = folder.appendingPathComponent("audio-16k.wav")
        // "me" only in the first second, where the mic is silent.
        let gate = (0..<20).map { $0 < 10 }
        try await WhisperAudio.export(video: video, to: wav, gate: gate)
        let file = try Self.readWAV(wav)
        #expect(Self.rms(file.samples, from: 0.2, to: 0.8) > 0.25)
        #expect(Self.rms(file.samples, from: 1.2, to: 1.8) < 0.01)
    }
}
