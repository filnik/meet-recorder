import Foundation

/// A `tool_use` block of an `assistant` event, with the input fields that tell which step is running.
public struct ToolUse: Sendable, Equatable {
    public var name: String
    public var command: String?
    public var filePath: String?
    public var description: String?

    public init(name: String, command: String? = nil, filePath: String? = nil, description: String? = nil) {
        self.name = name
        self.command = command
        self.filePath = filePath
        self.description = description
    }
}

/// `rate_limit_event.rate_limit_info`.
public struct RateLimit: Sendable, Equatable {
    public var status: String
    public var resetsAt: Date?
    public var kind: String?

    public init(status: String, resetsAt: Date?, kind: String?) {
        self.status = status
        self.resetsAt = resetsAt
        self.kind = kind
    }

    public var isRejected: Bool { status == "rejected" }
}

/// A `result` event. A run with a background task emits more than one; only the last counts.
public struct ClaudeResult: Sendable, Equatable {
    public var isError: Bool
    public var subtype: String?
    public var sessionId: String?
    public var text: String?
    /// The raw JSON of `structured_output`, nil when absent or null.
    public var structuredOutput: Data?
    public var apiErrorStatus: Int?

    public init(
        isError: Bool, subtype: String?, sessionId: String?, text: String?, structuredOutput: Data?,
        apiErrorStatus: Int?
    ) {
        self.isError = isError
        self.subtype = subtype
        self.sessionId = sessionId
        self.text = text
        self.structuredOutput = structuredOutput
        self.apiErrorStatus = apiErrorStatus
    }
}

public enum StreamEvent: Sendable, Equatable {
    case initialized(sessionId: String)
    case toolUse(ToolUse)
    case rateLimit(RateLimit)
    case result(ClaudeResult)
    case other
}

/// Parses `claude -p --output-format stream-json --verbose` output, one JSON object per line.
public enum ClaudeStream {
    public static func parse(line: String) -> [StreamEvent] {
        guard let data = line.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let type = object["type"] as? String
        else { return [] }
        switch type {
        case "system":
            guard object["subtype"] as? String == "init", let id = object["session_id"] as? String else { return [.other] }
            return [.initialized(sessionId: id)]
        case "assistant":
            let message = object["message"] as? [String: Any]
            let blocks = message?["content"] as? [[String: Any]] ?? []
            let tools = blocks.filter { $0["type"] as? String == "tool_use" }.map { block -> StreamEvent in
                let input = block["input"] as? [String: Any] ?? [:]
                return .toolUse(
                    ToolUse(
                        name: block["name"] as? String ?? "", command: input["command"] as? String,
                        filePath: (input["file_path"] ?? input["path"]) as? String,
                        description: (input["description"] ?? input["prompt"]) as? String))
            }
            return tools.isEmpty ? [.other] : tools
        case "rate_limit_event":
            let info = object["rate_limit_info"] as? [String: Any] ?? [:]
            return [
                .rateLimit(
                    RateLimit(
                        status: info["status"] as? String ?? "", resetsAt: epoch(info["resetsAt"]),
                        kind: info["rateLimitType"] as? String))
            ]
        case "result":
            var structured: Data?
            if let output = object["structured_output"], !(output is NSNull) {
                structured = try? JSONSerialization.data(withJSONObject: output, options: [.fragmentsAllowed])
            }
            return [
                .result(
                    ClaudeResult(
                        isError: object["is_error"] as? Bool ?? false, subtype: object["subtype"] as? String,
                        sessionId: object["session_id"] as? String,
                        text: (object["result"] as? String) ?? (object["errors"] as? [String])?.joined(separator: "\n"),
                        structuredOutput: structured, apiErrorStatus: object["api_error_status"] as? Int))
            ]
        default:
            return [.other]
        }
    }

    static func epoch(_ value: Any?) -> Date? {
        guard let number = value as? NSNumber else { return nil }
        let seconds = number.doubleValue
        // resetsAt is in seconds; guard against a millisecond value.
        return Date(timeIntervalSince1970: seconds > 10_000_000_000 ? seconds / 1000 : seconds)
    }
}

/// What a whole run said, accumulated event by event.
public struct StreamSummary: Sendable, Equatable {
    public var sessionId: String?
    public var results: [ClaudeResult] = []
    public var lastRateLimit: RateLimit?
    public var rejectedRateLimit: RateLimit?
    public var toolUses = 0

    public init() {}

    public mutating func add(_ event: StreamEvent) {
        switch event {
        case .initialized(let id):
            sessionId = sessionId ?? id
        case .toolUse:
            toolUses += 1
        case .rateLimit(let limit):
            lastRateLimit = limit
            if limit.isRejected { rejectedRateLimit = limit }
        case .result(let result):
            results.append(result)
            if let id = result.sessionId { sessionId = id }
        case .other:
            break
        }
    }

    /// The run is over at process exit; the last result is the one that carries the answer.
    public var finalResult: ClaudeResult? { results.last }

    public var structuredOutput: Data? { finalResult?.structuredOutput }
}
