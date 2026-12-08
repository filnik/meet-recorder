// meet-spike: throwaway spike for Meet Recorder. Build with ./build.sh, run `meet-spike watch --out <dir>`.
import AVFoundation
import CoreAudio
import CoreMedia
import Foundation
import ScreenCaptureKit
import VideoToolbox

let pollSeconds = 2.0
let startAfterSeconds = 5.0
let stopAfterSeconds = 20.0
let statsSeconds = 30.0
let longSide = 1920.0
let fps: Int32 = 10
let videoBitsPerSecond = 1_200_000
let audioBitsPerSecond = 64_000
let ffprobePath = "/opt/homebrew/bin/ffprobe"
let chromePrefix = "com.google.Chrome"

// MARK: - Output helpers

let isoFormatter: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    f.timeZone = .current
    return f
}()

func clock(_ date: Date) -> String {
    let c = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
    return String(format: "%02d:%02d:%02d", c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
}

func say(_ message: String) {
    print("[\(clock(Date()))] \(message)")
}

// JSONSerialization prints Double with 17 digits; a decimal number keeps the rounding.
func num(_ value: Double, _ digits: Int = 3) -> NSNumber {
    guard value.isFinite else { return 0 }
    return NSDecimalNumber(string: String(format: "%.\(digits)f", value))
}

func jsonString(_ object: Any, pretty: Bool = false) -> String {
    var options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes]
    if pretty { options.insert(.prettyPrinted) }
    guard let data = try? JSONSerialization.data(withJSONObject: object, options: options) else { return "{}" }
    return String(decoding: data, as: UTF8.self)
}

func errorInfo(_ error: Error) -> [String: Any] {
    let e = error as NSError
    return ["domain": e.domain, "code": e.code, "desc": e.localizedDescription]
}

final class LineFile: @unchecked Sendable {
    private let handle: FileHandle
    private let lock = NSLock()

    init(_ url: URL) throws {
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        handle = try FileHandle(forWritingTo: url)
        handle.seekToEndOfFile()
    }

    func write(_ line: String) {
        lock.lock()
        handle.write(Data((line + "\n").utf8))
        lock.unlock()
    }

    func close() {
        try? handle.close()
    }
}

final class Events: @unchecked Sendable {
    let start = Date()
    private let file: LineFile

    init(_ url: URL) throws {
        file = try LineFile(url)
    }

    func emit(_ event: String, _ payload: [String: Any] = [:]) {
        let now = Date()
        var line = payload
        line["ev"] = event
        line["ts"] = isoFormatter.string(from: now)
        line["t"] = num(now.timeIntervalSince(start))
        file.write(jsonString(line))
    }
}

// MARK: - CoreAudio

func audioProperty<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T) -> T? {
    var address = AudioObjectPropertyAddress(
        mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var value = initial
    var size = UInt32(MemoryLayout<T>.size)
    let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) }
    return status == noErr ? value : nil
}

func audioString(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
    guard let value = audioProperty(object, selector, Unmanaged<CFString>?.none), let string = value else { return nil }
    return string.takeRetainedValue() as String
}

struct AudioProcess {
    let pid: pid_t
    let bundle: String
    let input: Bool
    let output: Bool

    var json: [String: Any] { ["pid": Int(pid), "bundle": bundle, "in": input, "out": output] }
}

func audioProcesses() -> [AudioProcess] {
    let system = AudioObjectID(kAudioObjectSystemObject)
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
    var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &objects) == noErr else { return [] }
    return objects.prefix(Int(size) / MemoryLayout<AudioObjectID>.size).compactMap { object in
        guard let pid = audioProperty(object, kAudioProcessPropertyPID, pid_t(0)) else { return nil }
        return AudioProcess(
            pid: pid,
            bundle: audioString(object, kAudioProcessPropertyBundleID) ?? "",
            input: (audioProperty(object, kAudioProcessPropertyIsRunningInput, UInt32(0)) ?? 0) != 0,
            output: (audioProperty(object, kAudioProcessPropertyIsRunningOutput, UInt32(0)) ?? 0) != 0)
    }.sorted { $0.pid < $1.pid }
}

func defaultInputDevice() -> [String: Any] {
    let system = AudioObjectID(kAudioObjectSystemObject)
    guard let device = audioProperty(system, kAudioHardwarePropertyDefaultInputDevice, AudioObjectID(0)), device != 0
    else { return ["name": "none", "running_somewhere": false] }
    let running = (audioProperty(device, kAudioDevicePropertyDeviceIsRunningSomewhere, UInt32(0)) ?? 0) != 0
    return ["id": Int(device), "name": audioString(device, kAudioObjectPropertyName) ?? "?", "running_somewhere": running]
}

func cpuSeconds() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    return Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1e6
        + Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1e6
}

func fileSize(_ url: URL) -> Int {
    ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? 0
}

// MARK: - Windows

struct Win {
    let sc: SCWindow
    let title: String
    let bundle: String
    let matches: Bool

    var id: CGWindowID { sc.windowID }
    var isChrome: Bool { bundle.hasPrefix(chromePrefix) }
    var area: CGFloat { sc.frame.width * sc.frame.height }

    var json: [String: Any] {
        [
            "id": Int(id), "title": title, "bundle": bundle, "pid": Int(sc.owningApplication?.processID ?? 0),
            "frame": [Int(sc.frame.origin.x), Int(sc.frame.origin.y), Int(sc.frame.width), Int(sc.frame.height)],
            "on_screen": sc.isOnScreen, "active": sc.isActive, "layer": sc.windowLayer, "matches": matches,
        ]
    }

    var label: String {
        "#\(id) [\(sc.isOnScreen ? "on" : "off")\(matches ? "" : ", no match")] \(title) (\(bundle))"
    }
}

// MARK: - Recorder

final class Recorder: NSObject, SCStreamOutput, SCStreamDelegate {
    struct Track {
        let name: String
        let input: AVAssetWriterInput
        var buffers = 0
        var frames = 0
        var droppedBuffers = 0
        var skippedBuffers = 0
        var format = ""
        var firstSeconds: Double?
        var sumSquares = 0.0
        var count = 0
        var bucketStart = 0.0
    }

    let window: Win
    let dir: URL
    let mp4: URL
    var onFailure: ((String) -> Void)?
    private(set) var videoWallStart: Date?

    private let events: Events
    private let levels: LineFile
    private let queue = DispatchQueue(label: "meet-spike.capture")
    private var stream: SCStream?
    private var streamAlive = false
    private var writer: AVAssetWriter!
    private var videoInput: AVAssetWriterInput!
    private var tracks: [Track] = []
    private var size = (w: 0, h: 0)
    private var hardwareRequired = true
    private var sessionStart: CMTime?
    private var lastPTS = CMTime.zero
    private var lastVideoSeconds: Double?
    private var framesWritten = 0
    private var framesDropped = 0
    private var statusCounts: [String: Int] = [:]
    private var gaps: [[NSNumber]] = []
    private var contentRect = ""
    private var failure: String?
    private var finished = false
    private var statsTimer: DispatchSourceTimer?
    private let wallStart = Date()
    private var captureStart = Date()
    private var wallLast = Date()
    private var cpuStart = 0.0
    private var cpuLast = 0.0
    private var cpuSamples: [Double] = []

    init(window: Win, dir: URL, events: Events) throws {
        self.window = window
        self.dir = dir
        self.events = events
        mp4 = dir.appendingPathComponent("call.mp4")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        levels = try LineFile(dir.appendingPathComponent("levels.jsonl"))
    }

    func start() async throws {
        let filter = SCContentFilter(desktopIndependentWindow: window.sc)
        let scale = Double(filter.pointPixelScale)
        let width = filter.contentRect.width * scale
        let height = filter.contentRect.height * scale
        let factor = min(1, longSide / max(width, height, 1))
        size = (max(2, Int((width * factor).rounded()) / 2 * 2), max(2, Int((height * factor).rounded()) / 2 * 2))

        let config = SCStreamConfiguration()
        config.width = size.w
        config.height = size.h
        config.scalesToFit = true
        config.minimumFrameInterval = CMTime(value: 1, timescale: fps)
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        config.colorSpaceName = CGColorSpace.sRGB
        config.showsCursor = true
        config.ignoreShadowsSingleWindow = true
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48000
        config.channelCount = 1
        config.captureMicrophone = true

        writer = try AVAssetWriter(outputURL: mp4, fileType: .mp4)
        writer.movieFragmentInterval = CMTime(seconds: 10, preferredTimescale: 600)

        var video: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: size.w,
            AVVideoHeightKey: size.h,
            AVVideoEncoderSpecificationKey: [
                kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder as String: true
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: videoBitsPerSecond,
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoMaxKeyFrameIntervalDurationKey: 10,
                AVVideoAllowFrameReorderingKey: false,
            ] as [String: Any],
        ]
        if !writer.canApply(outputSettings: video, forMediaType: .video) {
            video[AVVideoEncoderSpecificationKey] = nil
            hardwareRequired = false
            events.emit("warning", ["what": "writer refused the hardware-only encoder specification"])
        }
        videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: video)
        videoInput.expectsMediaDataInRealTime = true
        writer.add(videoInput)

        let aac: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: audioBitsPerSecond,
        ]
        for name in ["call", "mic"] {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: aac)
            input.expectsMediaDataInRealTime = true
            let title = AVMutableMetadataItem()
            title.identifier = .quickTimeUserDataTrackName
            title.value = name as NSString
            input.metadata = [title]
            writer.add(input)
            tracks.append(Track(name: name, input: input))
        }
        guard writer.startWriting() else {
            throw writer.error ?? NSError(domain: "meet-spike", code: 1, userInfo: [NSLocalizedDescriptionKey: "startWriting failed"])
        }

        cpuStart = cpuSeconds()
        cpuLast = cpuStart
        captureStart = Date()
        wallLast = captureStart
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        do {
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
            try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue)
            try await stream.startCapture()
        } catch {
            writer.cancelWriting()
            levels.close()
            throw error
        }
        queue.sync {
            self.stream = stream
            streamAlive = true
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + statsSeconds, repeating: statsSeconds)
            timer.setEventHandler { [weak self] in self?.sampleStats() }
            timer.resume()
            statsTimer = timer
        }
    }

    var outputSize: [Int] { [size.w, size.h] }
    var failureReason: String? { queue.sync { failure } }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !finished, failure == nil, buffer.isValid else { return }
        switch type {
        case .screen: video(buffer)
        case .audio: audio(buffer, 0)
        case .microphone: audio(buffer, 1)
        @unknown default: break
        }
    }

    private func video(_ buffer: CMSampleBuffer) {
        guard
            let list = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
            let info = list.first,
            let raw = info[.status] as? Int,
            let status = SCFrameStatus(rawValue: raw)
        else { return }
        statusCounts[Self.name(status), default: 0] += 1
        guard status == .complete || status == .started, buffer.imageBuffer != nil else { return }

        let pts = buffer.presentationTimeStamp
        if sessionStart == nil {
            writer.startSession(atSourceTime: pts)
            sessionStart = pts
            videoWallStart = Date()
            events.emit("video_start", ["dir": dir.lastPathComponent, "status": Self.name(status)])
        }
        let seconds = (pts - sessionStart!).seconds

        if let dictionary = info[.contentRect], let rect = CGRect(dictionaryRepresentation: dictionary as! CFDictionary) {
            let text = "\(Int(rect.origin.x)),\(Int(rect.origin.y)),\(Int(rect.width)),\(Int(rect.height))"
            if text != contentRect {
                contentRect = text
                events.emit("content_rect", [
                    "rect": text, "t_rec": num(seconds),
                    "content_scale": num((info[.contentScale] as? Double) ?? 0),
                    "scale_factor": num((info[.scaleFactor] as? Double) ?? 0),
                ])
                say("contenuto catturato: \(text) pt (uscita \(size.w)x\(size.h))")
            }
        }

        guard videoInput.isReadyForMoreMediaData else {
            framesDropped += 1
            return
        }
        guard videoInput.append(buffer) else {
            fail("video append: \(writer.error.map { "\($0)" } ?? "unknown")")
            return
        }
        framesWritten += 1
        if let last = lastVideoSeconds, seconds - last > 1, gaps.count < 500 {
            gaps.append([num(last, 1), num(seconds - last, 1)])
        }
        lastVideoSeconds = seconds
        lastPTS = max(lastPTS, pts)
    }

    private func audio(_ buffer: CMSampleBuffer, _ index: Int) {
        guard let asbd = buffer.formatDescription?.audioStreamBasicDescription else { return }
        let pts = buffer.presentationTimeStamp
        let frames = buffer.numSamples
        guard let start = sessionStart, pts >= start, frames > 0 else {
            tracks[index].skippedBuffers += 1
            return
        }
        let seconds = (pts - start).seconds

        let isFloat = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
        let planar = asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        let format =
            "\(Int(asbd.mSampleRate)) Hz, \(asbd.mChannelsPerFrame) ch, \(asbd.mBitsPerChannel)-bit \(isFloat ? "float" : "int")\(planar ? " planar" : "")"
        if format != tracks[index].format {
            tracks[index].format = format
            events.emit("audio_format", ["track": tracks[index].name, "format": format, "t_rec": num(seconds)])
            say("audio \(tracks[index].name): \(format)")
        }
        if tracks[index].firstSeconds == nil { tracks[index].firstSeconds = seconds }
        measure(buffer, index, seconds, asbd)

        let input = tracks[index].input
        guard input.isReadyForMoreMediaData else {
            tracks[index].droppedBuffers += 1
            return
        }
        guard input.append(buffer) else {
            fail("\(tracks[index].name) append: \(writer.error.map { "\($0)" } ?? "unknown")")
            return
        }
        tracks[index].buffers += 1
        tracks[index].frames += frames
        let duration = buffer.duration.isValid ? buffer.duration : CMTime(value: CMTimeValue(frames), timescale: CMTimeScale(asbd.mSampleRate))
        lastPTS = max(lastPTS, pts + duration)
    }

    // RMS over all channels, one line per 100 ms of samples.
    private func measure(_ buffer: CMSampleBuffer, _ index: Int, _ seconds: Double, _ asbd: AudioStreamBasicDescription) {
        let rate = asbd.mSampleRate
        let bucket = max(1, Int(rate / 10))
        let isFloat = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
        let bits = asbd.mBitsPerChannel
        let perBuffer = asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0 ? 1 : Int(asbd.mChannelsPerFrame)
        let frames = buffer.numSamples
        try? buffer.withAudioBufferList { list, _ in
            for frame in 0..<frames {
                var sum = 0.0
                var channels = 0
                for audioBuffer in list {
                    guard let data = audioBuffer.mData else { continue }
                    for channel in 0..<perBuffer {
                        let i = frame * perBuffer + channel
                        let value: Double
                        if isFloat && bits == 32 {
                            value = Double(data.assumingMemoryBound(to: Float32.self)[i])
                        } else if !isFloat && bits == 16 {
                            value = Double(data.assumingMemoryBound(to: Int16.self)[i]) / 32768
                        } else if !isFloat && bits == 32 {
                            value = Double(data.assumingMemoryBound(to: Int32.self)[i]) / 2_147_483_648
                        } else {
                            value = 0
                        }
                        sum += value * value
                        channels += 1
                    }
                }
                if tracks[index].count == 0 { tracks[index].bucketStart = seconds + Double(frame) / rate }
                tracks[index].sumSquares += sum / Double(max(channels, 1))
                tracks[index].count += 1
                if tracks[index].count >= bucket {
                    let mean = tracks[index].sumSquares / Double(tracks[index].count)
                    let dbfs = mean > 1e-12 ? 10 * log10(mean) : -120
                    levels.write(String(
                        format: "{\"t\":%.2f,\"track\":\"%@\",\"dbfs\":%.1f}", tracks[index].bucketStart, tracks[index].name, dbfs))
                    tracks[index].sumSquares = 0
                    tracks[index].count = 0
                }
            }
        }
    }

    // MARK: SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async {
            self.streamAlive = false
            guard !self.finished else { return }
            self.events.emit("stream_error", errorInfo(error))
            let e = error as NSError
            self.fail("SCStream stopped: \(e.domain) \(e.code) \(e.localizedDescription)")
        }
    }

    func streamDidBecomeInactive(_ stream: SCStream) {
        events.emit("stream_inactive")
        say("SCStream: la finestra condivisa è stata chiusa (inactive)")
    }

    func streamDidBecomeActive(_ stream: SCStream) {
        events.emit("stream_active")
    }

    private func fail(_ reason: String) {
        guard !finished, failure == nil else { return }
        failure = reason
        events.emit("rec_error", ["reason": reason])
        say("ERRORE registrazione: \(reason)")
        onFailure?(reason)
    }

    // MARK: Stats and stop

    private func sampleStats(final: Bool = false) {
        let now = Date()
        let cpu = cpuSeconds()
        let elapsed = now.timeIntervalSince(wallLast)
        guard elapsed > 0.5 else { return }
        let percent = (cpu - cpuLast) / elapsed * 100
        if !final || elapsed >= 5 || cpuSamples.isEmpty { cpuSamples.append(percent) }
        cpuLast = cpu
        wallLast = now
        let bytes = fileSize(mp4)
        events.emit("stats", [
            "bytes": bytes, "cpu_pct": num(percent, 1), "frames_written": framesWritten, "frames_dropped": framesDropped,
            "frame_status": statusCounts, "call_frames": tracks[0].frames, "mic_frames": tracks[1].frames,
            "t_rec": num(sessionStart == nil ? 0 : (lastPTS - sessionStart!).seconds, 1),
        ])
        say(String(
            format: "rec %@: %.1f MB, CPU %.1f%%, %d frame video, audio call %.0f s / mic %.0f s",
            dir.lastPathComponent, Double(bytes) / 1e6, percent, framesWritten,
            Double(tracks[0].frames) / 48000, tracks[1].format.isEmpty ? 0 : Double(tracks[1].frames) / micRate))
    }

    private var micRate: Double {
        Double(tracks[1].format.split(separator: " ").first.flatMap { Int($0) } ?? 48000)
    }

    func stop(reason: String) async -> [String: Any] {
        let live: SCStream? = queue.sync {
            statsTimer?.cancel()
            statsTimer = nil
            let live = streamAlive ? stream : nil
            streamAlive = false
            return live
        }
        if let live {
            do { try await live.stopCapture() } catch { events.emit("warning", ["what": "stopCapture"].merging(errorInfo(error)) { a, _ in a }) }
        }
        let hadSession: Bool = queue.sync {
            sampleStats(final: true)
            finished = true
            return sessionStart != nil
        }
        if hadSession, writer.status == .writing {
            videoInput.markAsFinished()
            tracks.forEach { $0.input.markAsFinished() }
            writer.endSession(atSourceTime: lastPTS)
            await writer.finishWriting()
        } else if writer.status == .writing {
            writer.cancelWriting()
        }
        levels.close()

        let duration = hadSession ? (lastPTS - sessionStart!).seconds : 0
        let wall = Date().timeIntervalSince(captureStart)
        let bytes = fileSize(mp4)
        let cpuTotal = cpuSeconds() - cpuStart
        var summary: [String: Any] = [
            "dir": dir.path,
            "stop_reason": reason,
            "window": window.json,
            "started_at": isoFormatter.string(from: wallStart),
            "video_t0": videoWallStart.map { isoFormatter.string(from: $0) } ?? NSNull(),
            "ended_at": isoFormatter.string(from: Date()),
            "duration_s": num(duration, 2),
            "bytes": bytes,
            "mb_per_hour": num(duration > 0 ? Double(bytes) / 1e6 / (duration / 3600) : 0, 1),
            "cpu_avg_pct": num(wall > 0 ? cpuTotal / wall * 100 : 0, 1),
            "cpu_peak_pct": num(cpuSamples.max() ?? 0, 1),
            "cpu_samples_pct": cpuSamples.map { num($0, 1) },
            "writer_status": writer.status == .completed ? "completed" : "status \(writer.status.rawValue): \(writer.error.map { "\($0)" } ?? "no error")",
            "video": [
                "width": size.w, "height": size.h, "fps_cap": Int(fps), "target_kbps": videoBitsPerSecond / 1000,
                "hardware_encoder_required": hardwareRequired, "frames_written": framesWritten,
                "frames_dropped": framesDropped, "frame_status": statusCounts, "gaps_over_1s": gaps,
            ] as [String: Any],
            "audio": Dictionary(uniqueKeysWithValues: tracks.map { track in
                (track.name, [
                    "samples": track.frames, "buffers": track.buffers, "dropped_buffers": track.droppedBuffers,
                    "buffers_before_video_start": track.skippedBuffers,
                    "source_format": track.format, "first_buffer_s": track.firstSeconds.map { num($0) } ?? NSNull(),
                ] as [String: Any])
            }),
        ]
        if let failure { summary["error"] = failure }
        summary["ffprobe_streams"] = bytes > 0 ? Self.ffprobe(mp4) : "no file"
        return summary
    }

    static func ffprobe(_ url: URL) -> Any {
        guard FileManager.default.isExecutableFile(atPath: ffprobePath) else { return "ffprobe not found at \(ffprobePath)" }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ffprobePath)
        process.arguments = [
            "-v", "error", "-show_entries",
            "stream=index,codec_type,codec_name,codec_tag_string,profile,width,height,pix_fmt,avg_frame_rate,sample_rate,channels,bit_rate,start_time,duration,nb_frames:stream_tags:stream_disposition=default",
            "-of", "json", url.path,
        ]
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        do { try process.run() } catch { return "ffprobe failed to start: \(error.localizedDescription)" }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let errors = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let streams = json["streams"] {
            return streams
        }
        return "ffprobe exit \(process.terminationStatus): \(errors.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    static func name(_ status: SCFrameStatus) -> String {
        switch status {
        case .complete: return "complete"
        case .idle: return "idle"
        case .blank: return "blank"
        case .suspended: return "suspended"
        case .started: return "started"
        case .stopped: return "stopped"
        @unknown default: return "unknown"
        }
    }
}

// MARK: - Watcher

@MainActor
final class Watcher {
    let out: URL
    let regex: NSRegularExpression
    let force: Bool
    let events: Events

    private var recorder: Recorder?
    private var busy = false
    private var stopping = false
    private var gotContent = false
    private var inCallSince: Date?
    private var outSince: Date?
    private var tracked = Set<CGWindowID>()
    private var lastEvent: [String: String] = [:]
    private var lastRecordedFrame = CGRect.zero
    private var failures = 0
    private var titleTimeline: [(date: Date, windows: [String])] = []
    private var audioTimeline: [(date: Date, state: [String: Any])] = []
    private var recordings: [[String: Any]] = []

    nonisolated init(out: URL, regex: NSRegularExpression, force: Bool) throws {
        self.out = out
        self.regex = regex
        self.force = force
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        events = try Events(out.appendingPathComponent("events.jsonl"))
    }

    func prepare() async {
        var mic = AVCaptureDevice.authorizationStatus(for: .audio)
        if mic == .notDetermined {
            say("permesso Microfono non ancora deciso: lo chiedo (la richiesta va all'app terminale)")
            _ = await AVCaptureDevice.requestAccess(for: .audio)
            mic = AVCaptureDevice.authorizationStatus(for: .audio)
        }
        let micName = ["notDetermined", "restricted", "denied", "authorized"][min(max(mic.rawValue, 0), 3)]
        let screen = CGPreflightScreenCaptureAccess()
        events.emit("watch_start", [
            "regex": regex.pattern, "force": force, "pid": Int(getpid()), "screen_preflight": screen, "mic_tcc": micName,
            "out": out.path,
        ])
        say("watch: regex '\(regex.pattern)'\(force ? ", --force" : ""), pid \(getpid()), Registrazione schermo preflight=\(screen), Microfono=\(micName)")
        if mic != .authorized {
            events.emit("error", ["where": "TCC microphone", "desc": "AVCaptureDevice.authorizationStatus(for: .audio) = \(micName)"])
            say("ERRORE TCC: Microfono \(micName) per l'app terminale. Concedilo in Impostazioni > Privacy e sicurezza > Microfono.")
            exit(3)
        }
    }

    private func changed(_ event: String, _ payload: [String: Any]) -> Bool {
        let text = jsonString(payload)
        if lastEvent[event] == text { return false }
        lastEvent[event] = text
        events.emit(event, payload)
        return true
    }

    func tick() async {
        guard !stopping else { return }
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        } catch {
            events.emit("error", ["where": "SCShareableContent"].merging(errorInfo(error)) { a, _ in a })
            let e = error as NSError
            say("ERRORE SCShareableContent: \(e.domain) \(e.code) \(e.localizedDescription)")
            if !gotContent {
                say("Senza il permesso Registrazione schermo (per l'app terminale) lo spike non può partire.")
                exit(2)
            }
            return
        }
        gotContent = true
        guard !stopping else { return }
        let now = Date()

        // Windows: every match, plus Chrome windows that matched before (tab switch, after leaving).
        var windows: [Win] = []
        for window in content.windows {
            let title = window.title ?? ""
            let bundle = window.owningApplication?.bundleIdentifier ?? ""
            let matches = !title.isEmpty
                && regex.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)) != nil
            let win = Win(sc: window, title: title, bundle: bundle, matches: matches)
            if matches && win.isChrome { tracked.insert(win.id) }
            if matches || tracked.contains(win.id) { windows.append(win) }
        }
        windows.sort { $0.id < $1.id }
        tracked.formIntersection(Set(windows.map(\.id)))
        _ = changed("windows", ["windows": windows.map(\.json)])
        let labels = windows.map(\.label)
        if titleTimeline.last?.windows != labels {
            titleTimeline.append((now, labels))
            say("finestre: \(labels.isEmpty ? "nessuna" : labels.joined(separator: " | "))")
        }

        // Audio: Chrome processes, our own process, every process holding an input.
        let processes = audioProcesses()
        let chrome = processes.filter { $0.bundle.hasPrefix(chromePrefix) }
        let own = processes.first { $0.pid == getpid() }
        let device = defaultInputDevice()
        _ = changed("audio", [
            "chrome": chrome.map(\.json),
            "self": own?.json ?? NSNull(),
            "input_users": processes.filter(\.input).map { "\($0.bundle.isEmpty ? "?" : $0.bundle):\($0.pid)" },
            "mic_device": device,
        ])

        // Decision.
        let chromeWindows = windows.filter { $0.matches && $0.isChrome }
        let chromeInput = chrome.contains(where: \.input)
        let inCall = !chromeWindows.isEmpty && chromeInput
        let recordedAlive = recorder.map { r in windows.contains { $0.id == r.window.id } } ?? false
        let keepAlive = recorder != nil && recordedAlive && (force || chromeInput)
        let candidates = force ? windows.filter(\.matches) : chromeWindows
        let wantsRecording = force ? !candidates.isEmpty : inCall
        if changed("in_call", [
            "in_call": inCall, "chrome_window": !chromeWindows.isEmpty, "chrome_input": chromeInput, "force": force,
            "keep_alive": keepAlive, "recording": recorder != nil,
        ]) {
            say("in call=\(inCall) (finestra Chrome=\(!chromeWindows.isEmpty), input Chrome=\(chromeInput), keep_alive=\(keepAlive))")
        }
        let state: [String: Any] = [
            "chrome_in": chromeInput, "chrome_out": chrome.contains(where: \.output),
            "self_in": own?.input ?? false, "self_out": own?.output ?? false,
            "mic_device_running": device["running_somewhere"] as? Bool ?? false,
            "in_call": inCall, "recording": recorder != nil,
        ]
        if audioTimeline.last.map({ jsonString($0.state) }) != jsonString(state) { audioTimeline.append((now, state)) }

        if let recorder, let current = windows.first(where: { $0.id == recorder.window.id }),
            current.sc.frame.size != lastRecordedFrame.size
        {
            events.emit("window_resized", [
                "id": Int(current.id),
                "from": [Int(lastRecordedFrame.width), Int(lastRecordedFrame.height)],
                "to": [Int(current.sc.frame.width), Int(current.sc.frame.height)],
            ])
            say("finestra registrata ridimensionata: \(Int(lastRecordedFrame.width))x\(Int(lastRecordedFrame.height)) -> \(Int(current.sc.frame.width))x\(Int(current.sc.frame.height)) pt")
            lastRecordedFrame = current.sc.frame
        }

        if wantsRecording {
            if inCallSince == nil { inCallSince = now }
        } else {
            inCallSince = nil
        }
        if wantsRecording || keepAlive {
            outSince = nil
        } else if outSince == nil {
            outSince = now
        }

        if recorder == nil, !busy, let since = inCallSince, force || now.timeIntervalSince(since) >= startAfterSeconds {
            let window = candidates.sorted {
                ($0.isChrome ? 1 : 0, $0.sc.isOnScreen ? 1 : 0, $0.area) > ($1.isChrome ? 1 : 0, $1.sc.isOnScreen ? 1 : 0, $1.area)
            }.first
            if let window { await startRecording(window) }
        } else if recorder != nil, let since = outSince, now.timeIntervalSince(since) >= stopAfterSeconds {
            await stopRecording(reason: "out of call for \(Int(stopAfterSeconds)) s")
        }
    }

    private func nextDir() -> URL {
        var index = 1
        while FileManager.default.fileExists(atPath: out.appendingPathComponent(String(format: "%03d", index)).path) {
            index += 1
        }
        return out.appendingPathComponent(String(format: "%03d", index))
    }

    private func startRecording(_ window: Win) async {
        busy = true
        let dir = nextDir()
        do {
            let new = try Recorder(window: window, dir: dir, events: events)
            new.onFailure = { [weak self] reason in
                Task { @MainActor in
                    self?.inCallSince = nil
                    await self?.stopRecording(reason: "error: \(reason)")
                }
            }
            try await new.start()
            recorder = new
            lastRecordedFrame = window.sc.frame
            events.emit("rec_start", ["dir": dir.path, "window": window.json, "output": new.outputSize])
            say("REC avviata in \(dir.path): \(window.label), uscita \(new.outputSize[0])x\(new.outputSize[1])")
            busy = false
            if let reason = new.failureReason { await stopRecording(reason: "error: \(reason)") }
        } catch {
            failures += 1
            inCallSince = nil
            events.emit("error", ["where": "start recording"].merging(errorInfo(error)) { a, _ in a })
            let e = error as NSError
            say("ERRORE avvio registrazione: \(e.domain) \(e.code) \(e.localizedDescription)")
            busy = false
            if failures >= 3 {
                say("tre avvii falliti di fila: esco")
                await shutdown(reason: "3 failed starts", code: 1)
            }
        }
    }

    private func timelines(relativeTo origin: Date) -> [String: Any] {
        [
            "title_timeline": titleTimeline.map {
                ["clock": clock($0.date), "t": num($0.date.timeIntervalSince(origin), 1), "windows": $0.windows] as [String: Any]
            },
            "chrome_audio_timeline": audioTimeline.map { entry -> [String: Any] in
                var item = entry.state
                item["clock"] = clock(entry.date)
                item["t"] = num(entry.date.timeIntervalSince(origin), 1)
                return item
            },
        ]
    }

    func stopRecording(reason: String) async {
        guard let current = recorder, !busy else { return }
        busy = true
        recorder = nil
        outSince = nil
        say("REC stop (\(reason)), chiudo il file…")
        var summary = await current.stop(reason: reason)
        let duration = (summary["duration_s"] as? NSNumber)?.doubleValue ?? 0
        failures = reason.hasPrefix("error") && duration < 10 ? failures + 1 : 0
        // Timeline times are seconds from the first video frame, so they index into call.mp4.
        summary.merge(timelines(relativeTo: current.videoWallStart ?? events.start)) { a, _ in a }
        let text = jsonString(summary, pretty: true)
        try? text.write(to: current.dir.appendingPathComponent("summary.json"), atomically: true, encoding: .utf8)
        print(text)
        events.emit("rec_stop", [
            "dir": current.dir.path, "reason": reason, "duration_s": summary["duration_s"] ?? 0,
            "bytes": summary["bytes"] ?? 0, "mb_per_hour": summary["mb_per_hour"] ?? 0,
        ])
        recordings.append([
            "dir": current.dir.path, "duration_s": summary["duration_s"] ?? 0, "mb_per_hour": summary["mb_per_hour"] ?? 0,
            "cpu_avg_pct": summary["cpu_avg_pct"] ?? 0, "stop_reason": reason,
        ])
        busy = false
        if failures >= 3 {
            say("tre registrazioni fallite di fila: esco")
            await shutdown(reason: "3 failed recordings", code: 1)
        }
    }

    func shutdown(reason: String, code: Int32 = 0) async {
        guard !stopping else { return }
        stopping = true
        while busy { try? await Task.sleep(nanoseconds: 50_000_000) }
        await stopRecording(reason: reason)
        var summary = timelines(relativeTo: events.start)
        summary["started_at"] = isoFormatter.string(from: events.start)
        summary["ended_at"] = isoFormatter.string(from: Date())
        summary["recordings"] = recordings
        try? jsonString(summary, pretty: true)
            .write(to: out.appendingPathComponent("watch-summary.json"), atomically: true, encoding: .utf8)
        events.emit("watch_stop", ["reason": reason])
        say("fine (\(reason)); eventi in \(out.path)/events.jsonl")
        exit(code)
    }
}

// MARK: - Main

func usage() -> Never {
    print("usage: meet-spike watch --out <dir> [--title-regex '<re>'] [--force]")
    exit(64)
}

setlinebuf(stdout)
var arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.first == "watch" else { usage() }
arguments.removeFirst()
var outPath: String?
var pattern = "Meet|meet\\.google"
var force = false
while !arguments.isEmpty {
    let argument = arguments.removeFirst()
    switch argument {
    case "--out" where !arguments.isEmpty: outPath = arguments.removeFirst()
    case "--title-regex" where !arguments.isEmpty: pattern = arguments.removeFirst()
    case "--force": force = true
    default: usage()
    }
}
guard let outPath else { usage() }
guard let regex = try? NSRegularExpression(pattern: pattern) else {
    print("invalid --title-regex: \(pattern)")
    exit(64)
}

let watcher: Watcher
do {
    watcher = try Watcher(out: URL(fileURLWithPath: outPath), regex: regex, force: force)
} catch {
    print("cannot write to \(outPath): \(error.localizedDescription)")
    exit(73)
}

signal(SIGINT, SIG_IGN)
signal(SIGTERM, SIG_IGN)
let signalSources = [SIGINT, SIGTERM].map { number -> DispatchSourceSignal in
    let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
    source.setEventHandler {
        Task { @MainActor in await watcher.shutdown(reason: number == SIGINT ? "SIGINT" : "SIGTERM") }
    }
    source.resume()
    return source
}

Task { @MainActor in
    await watcher.prepare()
    while true {
        await watcher.tick()
        try? await Task.sleep(nanoseconds: UInt64(pollSeconds * 1e9))
    }
}
RunLoop.main.run()
