import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import MeetRecorderCore

/// The tier 1 manifest of extract_frames.py, with `mode: "live"`, and its contact sheets.
struct FramesManifestTests {
    func frames(_ count: Int, displayEvery: Int = 0) -> [FramesManifest.Frame] {
        (0..<count).map { i in
            FramesManifest.Frame(
                file: "frames/t_\(i * 5).jpg", tS: i * 5, source: displayEvery > 0 && i % displayEvery == 0 ? .display : .window)
        }
    }

    func manifest(_ frames: [FramesManifest.Frame]) -> FramesManifest {
        FramesManifest(
            durationS: 120.5, sourceResolution: "1920x1080", hasAudio: true, frameCount: frames.count, maxFrames: 240,
            truncated: false, frames: frames, sheets: FramesManifest.sheets(for: frames))
    }

    @Test func `the manifest has the tier one keys of extract frames and only display frames carry a source`() throws {
        let data = try JSON.encoder().encode(manifest(frames(3, displayEvery: 2)))
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        for key in ["video", "duration_s", "source_resolution", "has_audio", "mode", "tier", "frames", "sheets"] {
            #expect(json[key] != nil, "missing \(key)")
        }
        #expect(json["mode"] as? String == "live")
        #expect(json["tier"] as? Int == 1)
        #expect(json["video"] as? String == "call.mp4")
        let frames = json["frames"] as? [[String: Any]] ?? []
        #expect(frames.map { $0["t_s"] as? Int } == [0, 5, 10])
        #expect(frames.map { $0["source"] as? String } == ["display", nil, "display"])
        let sheet = (json["sheets"] as? [[String: Any]])?.first ?? [:]
        #expect(Set(sheet.keys) == ["file", "layout", "reading_order", "tile_size", "timestamps_s"])
        #expect(sheet["reading_order"] as? String == "left-to-right, top-to-bottom")
    }

    @Test func `sixteen frames fill a sheet and the rest start the next one in time order`() {
        let sheets = FramesManifest.sheets(for: frames(18).reversed())
        #expect(sheets.map(\.file) == ["sheets/sheet_001.jpg", "sheets/sheet_002.jpg"])
        #expect(sheets.map(\.layout) == ["4x4", "4x4"])
        #expect(sheets.map(\.tileSize) == ["480x270", "480x270"])
        #expect(sheets[0].timestampsS == Array(stride(from: 0, to: 80, by: 5)))
        #expect(sheets[1].timestampsS == [80, 85])
    }

    @Test func `sheets are drawn at the size of the ffmpeg tile filter`() throws {
        let folder = try temporaryDirectory()
        defer { cleanup(folder) }
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("frames"), withIntermediateDirectories: true)
        let context = CGContext(
            data: nil, width: 320, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 200))
        let image = context.makeImage()!
        let list = frames(17)
        for frame in list { try SheetRenderer.writeJPEG(image, to: folder.appendingPathComponent(frame.file), quality: 0.8) }

        try SheetRenderer.render(manifest(list), in: folder)
        for name in ["sheet_001.jpg", "sheet_002.jpg"] {
            let source = CGImageSourceCreateWithURL(folder.appendingPathComponent("sheets/\(name)") as CFURL, nil)
            let sheet = source.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
            #expect(sheet?.width == 1940)
            #expect(sheet?.height == 1100)
        }
    }
}
