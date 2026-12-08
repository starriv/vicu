import Foundation

/// What a Vicu Assistant answer is about. It decides which data the server reads.
enum AssistantScope: Hashable, Sendable {
    case market
    case theme(slug: String, name: String)
    case stock(symbol: String)
    case portfolio

    /// Whether two scopes name the same thing, ignoring display names.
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

/// How the assistant is opened: on a scope, optionally running one of its preset tasks at once.
struct AssistantLaunch: Identifiable, Hashable, Sendable {
    let id = UUID()
    let scope: AssistantScope
    /// Wire name of an `AssistantTask` to run on open, such as `ASSISTANT_TASK_MARKET_ROTATION`.
    let task: String?

    init(scope: AssistantScope, task: String? = nil) {
        self.scope = scope
        self.task = task
    }

    static let marketRotationTask = "ASSISTANT_TASK_MARKET_ROTATION"
}

/// A preset task the server offers for a scope, with its title in the requested language.
struct AssistantTaskOption: Identifiable, Hashable, Sendable {
    /// Wire name of the `AssistantTask`.
    let task: String
    let title: String

    var id: String { task }
}

/// What the assistant offers the user now.
struct AssistantConfig: Equatable, Sendable {
    let isEnabled: Bool
    let isFreeQuestionAllowed: Bool
    let remainingToday: Int
    let resetsAt: Date?
    let maxQuestionCharacters: Int
    let tasks: [AssistantTaskOption]
}

/// One request for an answer.
struct AssistantAnswerRequest: Sendable {
    enum Input: Equatable, Sendable {
        case task(String)
        case followup(id: String)
        case question(String)
    }

    let scope: AssistantScope
    let input: Input
    let conversationID: String?
    /// The brokerage account whose positions the answer may use; `nil` leaves the answer unpersonalized.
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

/// A short table of figures placed in the answer. The server computes every figure.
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
        /// Percent as the server sends it: `1.5` means 1.5%.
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

/// One event of a streamed answer, in arrival order.
enum AssistantEvent: Equatable, Sendable {
    case context(AssistantContext)
    case delta(String)
    case block(AssistantBlock)
    case followups([AssistantFollowup])
    case done(AssistantDone)
}

/// `google.rpc.ErrorInfo` reasons of `vicu.app.v1.AssistantService` (`domain = "vicu.assistant"`).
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

/// One piece of an answer as shown: a heading, a paragraph, or a table of figures.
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

/// An answer as it accumulates from the stream: runs of text with blocks placed between them.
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

    /// The answer's text without its tables, for copying.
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

    /// Splits the text into headings (`## `) and paragraphs. Ids are positions, so a part keeps its
    /// identity while later text streams in.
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
