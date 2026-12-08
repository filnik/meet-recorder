import CoreImage
import CoreVideo
import Foundation

extension LumaFrame {
    /// The luma plane of a 4:2:0 bi-planar buffer (what both streams deliver), box-averaged down to `longSide`.
    public init?(pixelBuffer: CVPixelBuffer, longSide: Int = 160) {
        guard CVPixelBufferGetPlaneCount(pixelBuffer) >= 1 else { return nil }
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        let sourceWidth = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
        let sourceHeight = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
        guard sourceWidth > 0, sourceHeight > 0, let base = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0) else { return nil }
        let scale = Double(longSide) / Double(max(sourceWidth, sourceHeight))
        let width = max(1, Int((Double(sourceWidth) * scale).rounded()))
        let height = max(1, Int((Double(sourceHeight) * scale).rounded()))
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var pixels = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            let y0 = y * sourceHeight / height
            let y1 = max(y0 + 1, (y + 1) * sourceHeight / height)
            for x in 0..<width {
                let x0 = x * sourceWidth / width
                let x1 = max(x0 + 1, (x + 1) * sourceWidth / width)
                var sum = 0
                var count = 0
                // Every other pixel in each direction: plenty for block differences, a quarter of the reads.
                for sy in Swift.stride(from: y0, to: y1, by: 2) {
                    let row = bytes + sy * stride
                    for sx in Swift.stride(from: x0, to: x1, by: 2) {
                        sum += Int(row[sx])
                        count += 1
                    }
                }
                pixels[y * width + x] = UInt8(sum / max(count, 1))
            }
        }
        self.init(width: width, height: height, pixels: pixels)
    }
}

/// Writes the kept frames as JPEGs (long side 1600) into `frames/`, off the capture queue, and at stop the sheets
/// and `frames-manifest.json`.
public final class KeyframeWriter: @unchecked Sendable {
    private let folder: CallFolder
    private let queue = DispatchQueue(label: "dev.neednerd.meetrecorder.keyframes", qos: .utility)
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let log: EventLog
    private var frames: [FramesManifest.Frame] = []
    private var taken = Set<Int>()
    public private(set) var cappedSources = Set<FramesManifest.Source>()

    public init(folder: CallFolder, log: EventLog) {
        self.folder = folder
        self.log = log
    }

    public func markCapped(_ source: FramesManifest.Source) {
        queue.async { self.cappedSources.insert(source) }
    }

    public func write(_ pixelBuffer: CVPixelBuffer, at seconds: Double, source: FramesManifest.Source, decision: KeyframeDetector.Decision) {
        let box = PixelBufferBox(buffer: pixelBuffer)
        queue.async { [self] in
            let pixelBuffer = box.buffer
            let t = Int(seconds.rounded())
            guard !taken.contains(t) else {
                log.emit("keyframe_skipped", ["t_s": t, "source": source.rawValue, "why": "another frame has this second"])
                return
            }
            let name = "frames/t_\(t).jpg"
            do {
                try FileManager.default.createDirectory(at: folder.frames, withIntermediateDirectories: true)
                var image = CIImage(cvPixelBuffer: pixelBuffer)
                let longSide = max(image.extent.width, image.extent.height)
                if longSide > CGFloat(Settings.keyframeLongSide) {
                    let scale = CGFloat(Settings.keyframeLongSide) / longSide
                    image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale), highQualityDownsample: true)
                }
                guard let cgImage = context.createCGImage(image, from: image.extent.integral) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                try SheetRenderer.writeJPEG(cgImage, to: folder.url.appendingPathComponent(name), quality: 0.8)
                taken.insert(t)
                frames.append(.init(file: name, tS: t, source: source))
                log.emit("keyframe", [
                    "t_s": t, "source": source.rawValue, "reason": decision.reason.rawValue,
                    "changed": JSON.number(decision.changed), "count": frames.count,
                ])
            } catch {
                log.emit("keyframe_error", ["t_s": t].merging(error.logInfo) { a, _ in a })
            }
        }
    }

    /// Waits for the pending JPEGs, then draws the sheets and writes the manifest.
    public func finish(durationS: Double, sourceResolution: String?, hasAudio: Bool) throws -> FramesManifest {
        let (frames, capped) = queue.sync { (self.frames.sorted { $0.tS < $1.tS }, !self.cappedSources.isEmpty) }
        let manifest = FramesManifest(
            durationS: durationS.rounded(3), sourceResolution: sourceResolution, hasAudio: hasAudio,
            frameCount: frames.count, maxFrames: Settings.keyframeCap, truncated: capped, frames: frames,
            sheets: FramesManifest.sheets(for: frames))
        try SheetRenderer.render(manifest, in: folder.url)
        try JSON.write(manifest, to: folder.framesManifest)
        return manifest
    }
}

/// CVPixelBuffer is not marked Sendable; this one is only read after being handed over.
private struct PixelBufferBox: @unchecked Sendable {
    let buffer: CVPixelBuffer
}
