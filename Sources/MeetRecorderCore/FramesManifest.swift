import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// `frames-manifest.json`: the frames taken during the call (`mode: "live"`, `tier: 1`) and their contact sheets.
public struct FramesManifest: Codable, Sendable, Equatable {
    public enum Source: String, Codable, Sendable {
        /// The Meet window.
        case window
        /// The main display, while "Registra anche lo schermo che presento" is on.
        case display
    }

    public struct Frame: Codable, Sendable, Equatable {
        public var file: String
        public var tS: Int
        /// Only display frames carry it; the reason and the changed share of each frame are in the event log.
        public var source: Source?

        public init(file: String, tS: Int, source: Source) {
            self.file = file
            self.tS = tS
            self.source = source == .display ? .display : nil
        }

        enum CodingKeys: String, CodingKey {
            case file, source
            case tS = "t_s"
        }
    }

    public struct Sheet: Codable, Sendable, Equatable {
        public var file: String
        public var layout: String
        public var readingOrder = "left-to-right, top-to-bottom"
        public var tileSize: String
        /// Position i in reading order is `timestampsS[i]`.
        public var timestampsS: [Int]

        enum CodingKeys: String, CodingKey {
            case file, layout
            case readingOrder = "reading_order"
            case tileSize = "tile_size"
            case timestampsS = "timestamps_s"
        }
    }

    public var video = "call.mp4"
    public var durationS: Double
    public var sourceResolution: String?
    public var hasAudio: Bool
    public var mode = "live"
    public var tier = 1
    public var frameCount: Int
    public var maxFrames: Int
    public var truncated: Bool
    public var frames: [Frame]
    public var sheets: [Sheet]

    enum CodingKeys: String, CodingKey {
        case video, mode, tier, truncated, frames, sheets
        case durationS = "duration_s"
        case sourceResolution = "source_resolution"
        case hasAudio = "has_audio"
        case frameCount = "frame_count"
        case maxFrames = "max_frames"
    }

    /// Groups frames, in time order, into sheets of `columns × rows`, named `sheet_001.jpg`, `sheet_002.jpg`…
    public static func sheets(for frames: [Frame], columns: Int = Settings.sheetColumns, rows: Int = Settings.sheetRows) -> [Sheet] {
        let perSheet = columns * rows
        let sorted = frames.sorted { $0.tS < $1.tS }
        return stride(from: 0, to: sorted.count, by: perSheet).enumerated().map { index, start in
            Sheet(
                file: String(format: "sheets/sheet_%03d.jpg", index + 1), layout: "\(columns)x\(rows)",
                tileSize: "\(Settings.tileWidth)x\(Settings.tileHeight)",
                timestampsS: sorted[start..<min(start + perSheet, sorted.count)].map(\.tS))
        }
    }
}

/// Draws the contact sheets the way ffmpeg's `tile=4x4:padding=4:margin=4:color=white` filter does: white
/// border, tiles of 480×270. A frame of another shape is fitted inside its tile on dark gray.
public enum SheetRenderer {
    public static let padding = 4
    public static let margin = 4

    public static func size(columns: Int = Settings.sheetColumns, rows: Int = Settings.sheetRows) -> CGSize {
        CGSize(
            width: columns * Settings.tileWidth + (columns - 1) * padding + 2 * margin,
            height: rows * Settings.tileHeight + (rows - 1) * padding + 2 * margin)
    }

    /// Renders every sheet of `manifest` from the JPEGs under `folder`.
    public static func render(_ manifest: FramesManifest, in folder: URL) throws {
        let byTime = Dictionary(manifest.frames.map { ($0.tS, $0.file) }, uniquingKeysWith: { a, _ in a })
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("sheets"), withIntermediateDirectories: true)
        for sheet in manifest.sheets {
            let columns = Int(sheet.layout.split(separator: "x").first ?? "4") ?? Settings.sheetColumns
            let rows = Int(sheet.layout.split(separator: "x").last ?? "4") ?? Settings.sheetRows
            let size = size(columns: columns, rows: rows)
            guard let context = CGContext(
                data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { throw CocoaError(.fileWriteUnknown) }
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(origin: .zero, size: size))
            context.interpolationQuality = .high
            for (position, t) in sheet.timestampsS.enumerated() {
                let column = position % columns
                let row = position / columns
                // CoreGraphics counts rows from the bottom.
                let cell = CGRect(
                    x: margin + column * (Settings.tileWidth + padding),
                    y: Int(size.height) - margin - (row + 1) * Settings.tileHeight - row * padding,
                    width: Settings.tileWidth, height: Settings.tileHeight)
                context.setFillColor(CGColor(red: 0.13, green: 0.13, blue: 0.13, alpha: 1))
                context.fill(cell)
                guard let file = byTime[t], let image = loadImage(folder.appendingPathComponent(file)) else { continue }
                context.draw(image, in: fit(CGSize(width: image.width, height: image.height), in: cell))
            }
            guard let image = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
            try writeJPEG(image, to: folder.appendingPathComponent(sheet.file), quality: 0.8)
        }
    }

    static func fit(_ size: CGSize, in cell: CGRect) -> CGRect {
        let scale = min(cell.width / max(size.width, 1), cell.height / max(size.height, 1))
        let width = (size.width * scale).rounded()
        let height = (size.height * scale).rounded()
        return CGRect(x: cell.midX - width / 2, y: cell.midY - height / 2, width: width, height: height)
    }

    static func loadImage(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    public static func writeJPEG(_ image: CGImage, to url: URL, quality: Double) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }
}
