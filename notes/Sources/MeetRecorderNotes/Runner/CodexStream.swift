import Foundation

struct CodexStream {
    struct Usage: Decodable, Equatable {
        let inputTokens: Int
        let cachedInputTokens: Int
        let outputTokens: Int
        let reasoningOutputTokens: Int?
    }

    private struct Event: Decodable {
        let type: String
        let threadId: String?
        let message: String?
        let error: Failure?
        let usage: Usage?
        let item: Item?

        struct Failure: Decodable { let message: String }
        struct Item: Decodable {
            let type: String
            let command: String?
        }
    }

    private(set) var id: String?
    private(set) var inconsistent = false
    private(set) var completed = false
    private(set) var usage: Usage?
    private(set) var failed = false
    private var diagnostic = ""
    private(set) var forbiddenTool = false

    mutating func add(_ line: String, verifier: String) -> NotesPhase? {
        guard let event = try? NotesJSON.decoder.decode(Event.self, from: Data(line.utf8)) else { return nil }
        switch event.type {
        case "thread.started":
            if let value = event.threadId, let thread = UUID(uuidString: value),
               id == nil || id.flatMap(UUID.init(uuidString:)) == thread {
                if id == nil { id = value }
            } else {
                inconsistent = true
            }
        case "turn.started":
            completed = false
        case "turn.completed":
            completed = id != nil
            usage = event.usage
        case "turn.failed":
            failed = true
            diagnostic = event.error?.message ?? diagnostic
        case "error":
            diagnostic = event.message ?? diagnostic
        case "item.started", "item.completed":
            if let item = event.item {
                if ["mcp_tool_call", "web_search"].contains(item.type) { forbiddenTool = true }
                if event.type == "item.started", item.type == "command_execution",
                   item.command?.contains("verify_quotes.py") == true,
                   item.command?.contains(verifier) == true, item.command?.contains("--strict") == true {
                    return .verify
                }
            }
        default: break
        }
        return nil
    }

    func failure(cancelled: Bool, missing: Bool, status: Int32, stderr: String) -> NotesFailure.Kind? {
        if cancelled { return .interrupted }
        if forbiddenTool { return .codexIsolation }
        if [129, 130, 137, 143].contains(status) { return .interrupted }
        if missing { return .codexNotFound }
        if inconsistent { return .minuteFailed }
        if status == 0, id != nil, completed, !failed { return nil }
        let details = diagnostic + "\n" + stderr
        let text = details.lowercased()
        if text.contains("usage limit") || text.contains("rate limit") || text.contains("429 too many requests") {
            let reset = details.firstMatch(
                of: /\b[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]+)?(?:Z|[+-][0-9]{2}:[0-9]{2})\b/
            ).flatMap { NotesJSON.date(String($0.output)) }
            return .usageLimit(resetsAt: reset)
        }
        if text.contains("not logged in") || text.contains("authentication required") ||
            text.contains("token is expired") || text.contains("token expired") || text.contains("401 unauthorized") {
            return .codexLogin
        }
        return .minuteFailed
    }
}
