import Foundation

protocol VicuAssistantServicing: Sendable {
    func fetchConfig(scope: AssistantScope, locale: Locale) async throws -> AssistantConfig
    /// Streams one answer. The stream ends after `.done`; it throws when the answer fails or is cut off.
    func streamAnswer(_ request: AssistantAnswerRequest) -> AsyncThrowingStream<AssistantEvent, Error>
}

/// Connect-JSON client for `vicu.app.v1.AssistantService`.
struct VicuAssistantClient: VicuAssistantServicing {
    let connect: VicuConnectTransport

    func fetchConfig(scope: AssistantScope, locale: Locale) async throws -> AssistantConfig {
        let response: GetAssistantConfigResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Assistant.getAssistantConfig,
            body: GetAssistantConfigRequestDTO(scope: AssistantScopeDTO(scope), locale: Self.localeCode(locale)),
            auth: .requiredAppSession
        )
        return response.toDomain()
    }

    func streamAnswer(_ request: AssistantAnswerRequest) -> AsyncThrowingStream<AssistantEvent, Error> {
        let payloads = connect.serverStream(
            path: APIPaths.VicuServer.Assistant.streamAnswer,
            body: StreamAnswerRequestDTO(request)
        )
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await payload in payloads {
                        if let event = Self.decodeEvent(payload) {
                            continuation.yield(event)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The server answers in Chinese for `zh` and in English for everything else.
    static func localeCode(_ locale: Locale) -> String {
        locale.language.languageCode?.identifier == "zh" ? "zh" : "en"
    }

    /// Decodes one stream message. Keepalives and events this build does not know return `nil`.
    static func decodeEvent(_ payload: Data) -> AssistantEvent? {
        guard let dto = try? JSONDecoder().decode(StreamAnswerResponseDTO.self, from: payload) else {
            return nil
        }
        return dto.toDomain()
    }
}

struct NoopVicuAssistantClient: VicuAssistantServicing {
    func fetchConfig(scope: AssistantScope, locale: Locale) async throws -> AssistantConfig {
        AssistantConfig(
            isEnabled: false,
            isFreeQuestionAllowed: false,
            remainingToday: 0,
            resetsAt: nil,
            maxQuestionCharacters: 0,
            tasks: []
        )
    }

    func streamAnswer(_ request: AssistantAnswerRequest) -> AsyncThrowingStream<AssistantEvent, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

// MARK: - Connect-JSON DTOs

private struct EmptyScopeDTO: Encodable, Sendable {}

struct AssistantScopeDTO: Encodable, Sendable {
    let scope: AssistantScope

    init(_ scope: AssistantScope) {
        self.scope = scope
    }

    private enum CodingKeys: String, CodingKey {
        case market, theme, stock, portfolio
    }

    private struct Theme: Encodable { let slug: String }
    private struct Stock: Encodable { let symbol: String }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch scope {
        case .market:
            try container.encode(EmptyScopeDTO(), forKey: .market)
        case .theme(let slug, _):
            try container.encode(Theme(slug: slug.lowercased()), forKey: .theme)
        case .stock(let symbol):
            try container.encode(Stock(symbol: symbol.uppercased()), forKey: .stock)
        case .portfolio:
            try container.encode(EmptyScopeDTO(), forKey: .portfolio)
        }
    }
}

private struct GetAssistantConfigRequestDTO: Encodable, Sendable {
    let scope: AssistantScopeDTO
    let locale: String
}

struct StreamAnswerRequestDTO: Encodable, Sendable {
    let request: AssistantAnswerRequest

    init(_ request: AssistantAnswerRequest) {
        self.request = request
    }

    private enum CodingKeys: String, CodingKey {
        case scope, task, followupId, question, conversationId, account, locale
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(AssistantScopeDTO(request.scope), forKey: .scope)
        switch request.input {
        case .task(let task):
            try container.encode(task, forKey: .task)
        case .followup(let id):
            try container.encode(id, forKey: .followupId)
        case .question(let question):
            try container.encode(question, forKey: .question)
        }
        if let conversationID = request.conversationID, !conversationID.isEmpty {
            try container.encode(conversationID, forKey: .conversationId)
        }
        try container.encodeIfPresent(request.account, forKey: .account)
        try container.encode(VicuAssistantClient.localeCode(request.locale), forKey: .locale)
    }
}

/// protojson leaves out fields at their zero value, so every field decodes with a default.
struct GetAssistantConfigResponseDTO: Decodable, Sendable {
    struct TaskDTO: Decodable, Sendable {
        let task: String?
        let title: String?
    }

    let enabled: Bool?
    let freeQuestionAllowed: Bool?
    let remainingToday: Int?
    let resetsAt: String?
    let maxQuestionChars: Int?
    let tasks: [TaskDTO]?

    func toDomain() -> AssistantConfig {
        AssistantConfig(
            isEnabled: enabled ?? false,
            isFreeQuestionAllowed: freeQuestionAllowed ?? false,
            remainingToday: remainingToday ?? 0,
            resetsAt: VicuProtoJSON.parseTimestamp(resetsAt),
            maxQuestionCharacters: maxQuestionChars ?? 0,
            tasks: (tasks ?? []).compactMap { dto in
                guard let task = VicuProtoJSON.nonEmptyString(dto.task),
                      let title = VicuProtoJSON.nonEmptyString(dto.title)
                else {
                    return nil
                }
                return AssistantTaskOption(task: task, title: title)
            }
        )
    }
}

struct StreamAnswerResponseDTO: Decodable, Sendable {
    struct ContextDTO: Decodable, Sendable {
        let sources: [String]?
        let asOf: String?
        let conversationId: String?
    }

    struct DeltaDTO: Decodable, Sendable {
        let text: String?
    }

    struct RowDTO: Decodable, Sendable {
        let label: String?
        let detail: String?
        let themeSlug: String?
        let symbol: String?
        let url: String?
        let changePercent: Double?
        let netInflow: Double?
        let weightPercent: Double?
        let amount: String?
        let price: Double?
        let unrealizedPl: String?

        private enum CodingKeys: String, CodingKey {
            case label, detail, themeSlug, symbol, url
            case changePercent, netInflow, weightPercent, amount, price, unrealizedPl
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            label = try? c.decode(String.self, forKey: .label)
            detail = try? c.decode(String.self, forKey: .detail)
            themeSlug = try? c.decode(String.self, forKey: .themeSlug)
            symbol = try? c.decode(String.self, forKey: .symbol)
            url = try? c.decode(String.self, forKey: .url)
            // A oneof member set to zero is still sent, so presence is what selects the value.
            changePercent = c.decodeProtoDoubleIfPresent(forKey: .changePercent)
            netInflow = c.decodeProtoDoubleIfPresent(forKey: .netInflow)
            weightPercent = c.decodeProtoDoubleIfPresent(forKey: .weightPercent)
            amount = try? c.decode(String.self, forKey: .amount)
            price = c.decodeProtoDoubleIfPresent(forKey: .price)
            unrealizedPl = try? c.decode(String.self, forKey: .unrealizedPl)
        }
    }

    struct BlockDTO: Decodable, Sendable {
        let id: String?
        let rows: [RowDTO]?
    }

    struct FollowupsDTO: Decodable, Sendable {
        struct Item: Decodable, Sendable {
            let id: String?
            let text: String?
        }

        let items: [Item]?
    }

    struct DoneDTO: Decodable, Sendable {
        let outcome: String?
        let remainingToday: Int?
        let freeQuestionAllowed: Bool?
    }

    let context: ContextDTO?
    let delta: DeltaDTO?
    let block: BlockDTO?
    let followups: FollowupsDTO?
    let done: DoneDTO?

    func toDomain() -> AssistantEvent? {
        if let context {
            return .context(AssistantContext(
                sources: (context.sources ?? []).compactMap(AssistantContextSource.init(rawValue:)),
                asOf: VicuProtoJSON.parseTimestamp(context.asOf),
                conversationID: context.conversationId ?? ""
            ))
        }
        if let delta {
            guard let text = delta.text, !text.isEmpty else { return nil }
            return .delta(text)
        }
        if let block {
            let rows = (block.rows ?? []).enumerated().compactMap { index, row in
                row.toDomain(id: index)
            }
            guard !rows.isEmpty else { return nil }
            return .block(AssistantBlock(id: block.id ?? "", rows: rows))
        }
        if let followups {
            let items = (followups.items ?? []).compactMap { item -> AssistantFollowup? in
                guard let id = VicuProtoJSON.nonEmptyString(item.id),
                      let text = VicuProtoJSON.nonEmptyString(item.text)
                else {
                    return nil
                }
                return AssistantFollowup(id: id, text: text)
            }
            return items.isEmpty ? nil : .followups(items)
        }
        if let done {
            return .done(AssistantDone(
                outcome: done.outcome.flatMap(AssistantOutcome.init(rawValue:)) ?? .completed,
                remainingToday: done.remainingToday ?? 0,
                isFreeQuestionAllowed: done.freeQuestionAllowed ?? false
            ))
        }
        return nil
    }
}

private extension StreamAnswerResponseDTO.RowDTO {
    func toDomain(id: Int) -> AssistantRow? {
        guard let label = VicuProtoJSON.nonEmptyString(label) else { return nil }

        let target: AssistantRow.Target?
        if let slug = VicuProtoJSON.nonEmptyString(themeSlug) {
            target = .theme(slug: slug)
        } else if let symbol = VicuProtoJSON.nonEmptyString(symbol) {
            target = .symbol(symbol.uppercased())
        } else if let raw = VicuProtoJSON.nonEmptyString(url),
                  let parsed = URL(string: raw),
                  parsed.scheme == "https" || parsed.scheme == "http" {
            target = .url(parsed)
        } else {
            target = nil
        }

        let posix = Locale(identifier: "en_US_POSIX")
        let value: AssistantRow.Value?
        if let changePercent {
            value = .changePercent(changePercent)
        } else if let netInflow {
            value = .netInflow(netInflow)
        } else if let weightPercent {
            value = .weightPercent(weightPercent)
        } else if let amount, let decimal = Decimal(string: amount, locale: posix) {
            value = .amount(decimal)
        } else if let price {
            value = .price(price)
        } else if let unrealizedPl, let decimal = Decimal(string: unrealizedPl, locale: posix) {
            value = .unrealizedPL(decimal)
        } else {
            value = nil
        }

        return AssistantRow(
            id: id,
            label: label,
            detail: detail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            target: target,
            value: value
        )
    }
}
