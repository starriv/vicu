import Foundation
import OSLog

protocol VicuThemeServicing: Sendable {
    func fetchThemes() async throws -> [InvestmentTheme]
    func fetchThemeDetail(slug: String) async throws -> InvestmentThemeDetail
}

/// Connect-JSON client for `vicu.app.v1.ThemeService`.
struct VicuThemeClient: VicuThemeServicing {
    private static let logger = Logger(subsystem: "com.starriv.vicu", category: "VicuThemes")

    let connect: VicuConnectTransport

    init(connect: VicuConnectTransport) {
        self.connect = connect
    }

    func fetchThemes() async throws -> [InvestmentTheme] {
        do {
            let response: ListThemesResponseDTO = try await connect.post(
                path: APIPaths.VicuServer.Themes.listThemes,
                body: EmptyThemesRequestDTO(),
                auth: .requiredAppSession
            )
            let themes = response.themes.map { $0.toDomain() }
            Self.logger.info("ListThemes returned \(themes.count, privacy: .public) themes")
            return themes
        } catch {
            Self.logger.error("ListThemes failed: \(error.localizedDescription, privacy: .public)")
            throw error
        }
    }

    func fetchThemeDetail(slug: String) async throws -> InvestmentThemeDetail {
        let normalizedSlug = slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedSlug.isEmpty else {
            throw APIClientError.invalidURL
        }

        let response: GetThemeResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Themes.getTheme,
            body: GetThemeRequestDTO(slug: normalizedSlug),
            auth: .requiredAppSession
        )
        guard let themeDTO = response.theme else {
            throw APIClientError.invalidResponse
        }
        return InvestmentThemeDetail(
            theme: themeDTO.toDomain(),
            members: response.members.map { $0.toDomain() }
        )
    }
}

struct NoopVicuThemeClient: VicuThemeServicing {
    func fetchThemes() async throws -> [InvestmentTheme] { [] }
    func fetchThemeDetail(slug: String) async throws -> InvestmentThemeDetail {
        throw VicuServerError.unauthenticatedSession
    }
}

// MARK: - Connect-JSON DTOs

private struct EmptyThemesRequestDTO: Encodable, Sendable {}

private struct GetThemeRequestDTO: Encodable, Sendable {
    let slug: String
}

struct ListThemesResponseDTO: Decodable, Sendable {
    let themes: [ThemeDTO]

    enum CodingKeys: String, CodingKey {
        case themes
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.themes = try container.decodeIfPresent([ThemeDTO].self, forKey: .themes) ?? []
    }
}

struct GetThemeResponseDTO: Decodable, Sendable {
    let theme: ThemeDTO?
    let members: [ThemeMemberDTO]

    enum CodingKeys: String, CodingKey {
        case theme
        case members
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.theme = try? container.decode(ThemeDTO.self, forKey: .theme)
        self.members = (try? container.decode([ThemeMemberDTO].self, forKey: .members)) ?? []
    }
}

struct ThemeDTO: Decodable, Sendable {
    let id: String
    let slug: String
    let name: String
    let nameZh: String
    let description: String
    let descriptionZh: String
    let memberCount: Int
    let quote: ThemeQuoteDTO?
    let updatedAt: String?
    let previewSymbols: [String]

    enum CodingKeys: String, CodingKey {
        case id
        case slug
        case name
        case nameZh
        case description
        case descriptionZh
        case memberCount
        case quote
        case updatedAt
        case previewSymbols
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? container.decode(String.self, forKey: .id)) ?? ""
        self.slug = (try? container.decode(String.self, forKey: .slug)) ?? ""
        self.name = (try? container.decode(String.self, forKey: .name)) ?? ""
        self.nameZh = (try? container.decode(String.self, forKey: .nameZh)) ?? ""
        self.description = (try? container.decode(String.self, forKey: .description)) ?? ""
        self.descriptionZh = (try? container.decode(String.self, forKey: .descriptionZh)) ?? ""
        self.memberCount = (try? container.decode(Int.self, forKey: .memberCount)) ?? 0
        self.quote = try? container.decode(ThemeQuoteDTO.self, forKey: .quote)
        self.updatedAt = try? container.decode(String.self, forKey: .updatedAt)
        self.previewSymbols = (try? container.decode([String].self, forKey: .previewSymbols)) ?? []
    }

    func toDomain() -> InvestmentTheme {
        InvestmentTheme(
            id: id.isEmpty ? slug : id,
            slug: slug,
            name: name,
            nameZh: nameZh,
            description: description,
            descriptionZh: descriptionZh,
            memberCount: memberCount,
            quote: quote?.toDomain(),
            updatedAt: VicuProtoJSON.parseTimestamp(updatedAt),
            previewSymbols: previewSymbols.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
                .filter { !$0.isEmpty }
        )
    }
}

struct ThemeQuoteDTO: Decodable, Sendable {
    let changePercent: Double
    let advancers: Int
    let decliners: Int
    let unchanged: Int
    let quotedCount: Int
    let memberCount: Int
    let sessionDateIso: String?
    let priceAsOf: String?
    let updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case changePercent
        case advancers
        case decliners
        case unchanged
        case quotedCount
        case memberCount
        case sessionDateIso
        case priceAsOf
        case updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.changePercent = container.decodeProtoDoubleIfPresent(forKey: .changePercent) ?? 0
        self.advancers = (try? container.decode(Int.self, forKey: .advancers)) ?? 0
        self.decliners = (try? container.decode(Int.self, forKey: .decliners)) ?? 0
        self.unchanged = (try? container.decode(Int.self, forKey: .unchanged)) ?? 0
        self.quotedCount = (try? container.decode(Int.self, forKey: .quotedCount)) ?? 0
        self.memberCount = (try? container.decode(Int.self, forKey: .memberCount)) ?? 0
        self.sessionDateIso = VicuProtoJSON.nonEmptyString(try? container.decode(String.self, forKey: .sessionDateIso))
        self.priceAsOf = try? container.decode(String.self, forKey: .priceAsOf)
        self.updatedAt = try? container.decode(String.self, forKey: .updatedAt)
    }

    func toDomain() -> ThemeQuoteSummary {
        ThemeQuoteSummary(
            changePercent: changePercent,
            advancers: advancers,
            decliners: decliners,
            unchanged: unchanged,
            quotedCount: quotedCount,
            memberCount: memberCount,
            sessionDateISO: sessionDateIso,
            priceAsOf: VicuProtoJSON.parseTimestamp(priceAsOf),
            updatedAt: VicuProtoJSON.parseTimestamp(updatedAt)
        )
    }
}

struct ThemeMemberDTO: Decodable, Sendable {
    let symbol: String
    let name: String
    let exchange: String
    let fractionable: Bool
    let note: String
    let checkedAt: String?
    let quote: ThemeMemberQuoteDTO?

    enum CodingKeys: String, CodingKey {
        case symbol
        case name
        case exchange
        case fractionable
        case note
        case checkedAt
        case quote
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.symbol = ((try? container.decode(String.self, forKey: .symbol)) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        self.name = (try? container.decode(String.self, forKey: .name)) ?? ""
        self.exchange = (try? container.decode(String.self, forKey: .exchange)) ?? ""
        self.fractionable = (try? container.decode(Bool.self, forKey: .fractionable)) ?? false
        self.note = (try? container.decode(String.self, forKey: .note)) ?? ""
        self.checkedAt = try? container.decode(String.self, forKey: .checkedAt)
        self.quote = try? container.decode(ThemeMemberQuoteDTO.self, forKey: .quote)
    }

    func toDomain() -> ThemeMember {
        ThemeMember(
            symbol: symbol,
            name: name,
            exchange: exchange,
            fractionable: fractionable,
            note: note,
            checkedAt: VicuProtoJSON.parseTimestamp(checkedAt),
            quote: quote?.toDomain()
        )
    }
}

struct ThemeMemberQuoteDTO: Decodable, Sendable {
    let price: Double
    let previousClose: Double
    let changePercent: Double
    let sessionDateIso: String?
    let priceAsOf: String?

    enum CodingKeys: String, CodingKey {
        case price
        case previousClose
        case changePercent
        case sessionDateIso
        case priceAsOf
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.price = container.decodeProtoDoubleIfPresent(forKey: .price) ?? 0
        self.previousClose = container.decodeProtoDoubleIfPresent(forKey: .previousClose) ?? 0
        self.changePercent = container.decodeProtoDoubleIfPresent(forKey: .changePercent) ?? 0
        self.sessionDateIso = VicuProtoJSON.nonEmptyString(try? container.decode(String.self, forKey: .sessionDateIso))
        self.priceAsOf = try? container.decode(String.self, forKey: .priceAsOf)
    }

    func toDomain() -> ThemeMemberQuote {
        ThemeMemberQuote(
            price: price,
            previousClose: previousClose,
            changePercent: changePercent,
            sessionDateISO: sessionDateIso,
            priceAsOf: VicuProtoJSON.parseTimestamp(priceAsOf)
        )
    }
}
