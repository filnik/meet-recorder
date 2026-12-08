import Foundation

/// JSON helpers shared by every file the app writes: dates in local ISO 8601 with offset, sorted keys, no escaped slashes.
public enum JSON {
    static let isoStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .current)
    static let isoStyleWhole = Date.ISO8601FormatStyle(timeZone: .current)

    public static func iso(_ date: Date) -> String { date.formatted(isoStyle) }

    public static func date(_ text: String) -> Date? {
        (try? isoStyle.parse(text)) ?? (try? isoStyleWhole.parse(text))
    }

    public static func encoder(pretty: Bool = true) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = pretty ? [.sortedKeys, .withoutEscapingSlashes, .prettyPrinted] : [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(iso(date))
        }
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = date(text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "not an ISO 8601 date: \(text)")
            }
            return date
        }
        return decoder
    }

    public static func write<T: Encodable>(_ value: T, to url: URL) throws {
        try encoder().encode(value).write(to: url, options: .atomic)
    }

    public static func read<T: Decodable>(_ type: T.Type, from url: URL) throws -> T {
        try decoder().decode(type, from: Data(contentsOf: url))
    }

    /// JSONSerialization prints a Double with 17 digits; a decimal number keeps the rounding.
    public static func number(_ value: Double, _ digits: Int = 3) -> NSNumber {
        guard value.isFinite else { return 0 }
        return NSDecimalNumber(string: String(format: "%.\(digits)f", value))
    }

    public static func line(_ object: [String: Any]) -> String {
        let options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes]
        guard JSONSerialization.isValidJSONObject(object),
            let data = try? JSONSerialization.data(withJSONObject: object, options: options)
        else { return "{\"ev\":\"unencodable\"}" }
        return String(decoding: data, as: UTF8.self)
    }
}

extension Double {
    /// Rounded to `digits` decimals: JSONEncoder prints the shortest form, so the files stay readable.
    public func rounded(_ digits: Int) -> Double {
        let scale = pow(10, Double(digits))
        return (self * scale).rounded() / scale
    }
}
