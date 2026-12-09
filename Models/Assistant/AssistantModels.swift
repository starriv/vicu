import Foundation

enum AssistantScope: Hashable, Sendable {
    case market
    case theme(slug: String, name: String)
    case stock(symbol: String)
    case portfolio

    func isSameSubject(as other: AssistantScope) -> Bool {
        switch (self, other) {
        case (.market, .market), (.portfolio, .portfolio):
            true
        case (.theme(let a, _), .theme(let b, _)):
            a == b
        case (.stock(let a), .stock(let b)):
            a == b
        default:
            false
        }
    }
}

struct AssistantLaunch: Identifiable, Hashable, Sendable {
    let id = UUID()
    let scope: AssistantScope
    let task: String?

    init(scope: AssistantScope, task: String? = nil) {
        self.scope = scope
        self.task = task
    }

    static let marketRotationTask = "ASSISTANT_TASK_MARKET_ROTATION"
}

struct AssistantTaskOption: Identifiable, Hashable, Sendable {
    let task: String
    let title: String

    var id: String { task }
}

struct AssistantConfig: Equatable, Sendable {
    let isEnabled: Bool
    let isFreeQuestionAllowed: Bool
    let remainingToday: Int
    let resetsAt: Date?
    let maxQuestionCharacters: Int
    let tasks: [AssistantTaskOption]
}

struct AssistantAnswerRequest: Sendable {
    enum Input: Equatable, Sendable {
        case task(String)
        case followup(id: String)
        case question(String)
    }

    let scope: AssistantScope
    let input: Input
    let conversationID: String?
    let account: VicuAccountTargetDTO?
    let locale: Locale
}

enum AssistantContextSource: String, Sendable {
    case themes = "ASSISTANT_CONTEXT_SOURCE_THEMES"
    case flows = "ASSISTANT_CONTEXT_SOURCE_FLOWS"
    case news = "ASSISTANT_CONTEXT_SOURCE_NEWS"
    case positions = "ASSISTANT_CONTEXT_SOURCE_POSITIONS"
    case stock = "ASSISTANT_CONTEXT_SOURCE_STOCK"
    case temperature = "ASSISTANT_CONTEXT_SOURCE_TEMPERATURE"
}

struct AssistantContext: Equatable, Sendable {
    let sources: [AssistantContextSource]
    let asOf: Date?
    let conversationID: String
}

struct AssistantBlock: Identifiable, Equatable, Sendable {
    let id: String
    let rows: [AssistantRow]
}

struct AssistantRow: Identifiable, Equatable, Sendable {
    enum Target: Equatable, Sendable {
        case theme(slug: String)
        case symbol(String)
        case url(URL)
    }

    enum Value: Equatable, Sendable {
        case changePercent(Double)
        case netInflow(Double)
        case weightPercent(Double)
        case amount(Decimal)
        case price(Double)
        case unrealizedPL(Decimal)
    }

    let id: Int
    let label: String
    let detail: String
    let target: Target?
    let value: Value?
}

struct AssistantFollowup: Identifiable, Hashable, Sendable {
    let id: String
    let text: String
}

enum AssistantOutcome: String, Sendable {
    case completed = "ASSISTANT_OUTCOME_COMPLETED"
    case refused = "ASSISTANT_OUTCOME_REFUSED"
    case truncated = "ASSISTANT_OUTCOME_TRUNCATED"
}

struct AssistantDone: Equatable, Sendable {
    let outcome: AssistantOutcome
    let remainingToday: Int
    let isFreeQuestionAllowed: Bool
}

enum AssistantEvent: Equatable, Sendable {
    case context(AssistantContext)
    case delta(String)
    case block(AssistantBlock)
    case followups([AssistantFollowup])
    case done(AssistantDone)
}

enum AssistantErrorReason: String, Sendable {
    case paused = "ASSISTANT_PAUSED"
    case blocked = "ASSISTANT_BLOCKED"
    case freeQuestionDisabled = "FREE_QUESTION_DISABLED"
    case dailyLimitReached = "DAILY_LIMIT_REACHED"
    case answerInProgress = "ANSWER_IN_PROGRESS"
    case conversationExpired = "CONVERSATION_EXPIRED"
    case positionsUnavailable = "POSITIONS_UNAVAILABLE"
}

extension VicuServerError {
    var assistantReason: AssistantErrorReason? {
        guard case .connectError(_, _, _, let reason?, _) = self else {
            return nil
        }
        return AssistantErrorReason(rawValue: reason)
    }
}

enum AssistantAnswerPart: Identifiable, Equatable, Sendable {
    case heading(id: Int, text: String)
    case paragraph(id: Int, text: String)
    case block(id: Int, block: AssistantBlock)

    var id: Int {
        switch self {
        case .heading(let id, _), .paragraph(let id, _), .block(let id, _):
            id
        }
    }
}

struct AssistantAnswer: Equatable, Sendable {
    enum Segment: Equatable, Sendable {
        case text(String)
        case block(AssistantBlock)
    }

    private(set) var segments: [Segment] = []

    var isEmpty: Bool { segments.isEmpty }

    mutating func append(text: String) {
        guard !text.isEmpty else { return }
        if case .text(let existing) = segments.last {
            segments[segments.count - 1] = .text(existing + text)
        } else {
            segments.append(.text(text))
        }
    }

    mutating func append(block: AssistantBlock) {
        guard !block.rows.isEmpty else { return }
        segments.append(.block(block))
    }

    var plainText: String {
        segments.compactMap { segment -> String? in
            if case .text(let text) = segment {
                return text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return nil
        }
        .filter { !$0.isEmpty }
        .joined(separator: "\n\n")
        .replacingOccurrences(of: "## ", with: "")
    }

    var parts: [AssistantAnswerPart] {
        var parts: [AssistantAnswerPart] = []
        var nextID = 0
        func takeID() -> Int {
            defer { nextID += 1 }
            return nextID
        }
        for segment in segments {
            switch segment {
            case .block(let block):
                parts.append(.block(id: takeID(), block: block))
            case .text(let text):
                var paragraph: [String] = []
                func flush() {
                    let joined = paragraph.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    paragraph.removeAll()
                    if !joined.isEmpty {
                        parts.append(.paragraph(id: takeID(), text: joined))
                    }
                }
                for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if trimmed.hasPrefix("## ") {
                        flush()
                        let heading = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
                        if !heading.isEmpty {
                            parts.append(.heading(id: takeID(), text: heading))
                        }
                    } else if trimmed.isEmpty {
                        flush()
                    } else {
                        paragraph.append(trimmed)
                    }
                }
                flush()
            }
        }
        return parts
    }
}
