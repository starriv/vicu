import Foundation

struct ThemeQuoteSummary: Codable, Equatable, Hashable, Sendable {
    /// Equal-weighted average session change in percent units (e.g. `1.5` means `+1.5%`).
    let changePercent: Double
    let advancers: Int
    let decliners: Int
    let unchanged: Int
    let quotedCount: Int
    let memberCount: Int
    /// Trading date in `YYYY-MM-DD` (America/New_York). Prefer this for display over localizing timestamps.
    let sessionDateISO: String?
    let priceAsOf: Date?
    let updatedAt: Date?

    /// Fraction representation compatible with `AppFormatter.signedPercent` (e.g. `0.015` for `+1.5%`).
    var changeFraction: Double {
        changePercent / 100.0
    }

    var isPositive: Bool {
        changePercent >= 0
    }

    var isPartialQuote: Bool {
        memberCount > 0 && quotedCount < memberCount
    }

    var totalBreadthCount: Int {
        max(advancers + decliners + unchanged, 0)
    }

    var advancerRatio: Double {
        let total = totalBreadthCount
        guard total > 0 else { return 0 }
        return Double(advancers) / Double(total)
    }

    var unchangedRatio: Double {
        let total = totalBreadthCount
        guard total > 0 else { return 0 }
        return Double(unchanged) / Double(total)
    }

    var declinerRatio: Double {
        let total = totalBreadthCount
        guard total > 0 else { return 0 }
        return Double(decliners) / Double(total)
    }
}

/// A theme's place in the server's heat ranking, recomputed after each trading session from the
/// members' daily prices and volumes.
struct ThemeHeat: Codable, Equatable, Hashable, Sendable {
    /// 0 to 100: the theme's blended standing among all ranked themes.
    let score: Double
    /// 1 is the hottest theme.
    let rank: Int
    /// Trading date the ranking is for, `YYYY-MM-DD` (America/New_York).
    let sessionDateISO: String?
    /// Equal-weighted member returns in percent units (e.g. `1.5` means `+1.5%`).
    let change5DPercent: Double
    let change20DPercent: Double

    var change5DFraction: Double { change5DPercent / 100.0 }
    var change20DFraction: Double { change20DPercent / 100.0 }
    var is5DPositive: Bool { change5DPercent >= 0 }
    var is20DPositive: Bool { change20DPercent >= 0 }
}

struct InvestmentTheme: Codable, Equatable, Hashable, Identifiable, Sendable {
    let id: String
    let slug: String
    let name: String
    let nameZh: String
    let description: String
    let descriptionZh: String
    let memberCount: Int
    let quote: ThemeQuoteSummary?
    let updatedAt: Date?
    let previewSymbols: [String]
    /// Nil until the server has ranked the theme.
    let heat: ThemeHeat?

    init(
        id: String,
        slug: String,
        name: String,
        nameZh: String = "",
        description: String = "",
        descriptionZh: String = "",
        memberCount: Int = 0,
        quote: ThemeQuoteSummary? = nil,
        updatedAt: Date? = nil,
        previewSymbols: [String] = [],
        heat: ThemeHeat? = nil
    ) {
        self.id = id.isEmpty ? slug : id
        self.slug = slug
        self.name = name
        self.nameZh = nameZh
        self.description = description
        self.descriptionZh = descriptionZh
        self.memberCount = memberCount
        self.quote = quote
        self.updatedAt = updatedAt
        self.previewSymbols = previewSymbols
        self.heat = heat
    }

    func withQuote(_ quote: ThemeQuoteSummary?) -> InvestmentTheme {
        InvestmentTheme(
            id: id,
            slug: slug,
            name: name,
            nameZh: nameZh,
            description: description,
            descriptionZh: descriptionZh,
            memberCount: memberCount,
            quote: quote,
            updatedAt: updatedAt,
            previewSymbols: previewSymbols,
            heat: heat
        )
    }

    func localizedName(locale: Locale) -> String {
        let isChinese = AppLocale.resolvedIdentifier(for: locale).hasPrefix("zh")
        if isChinese {
            let zh = nameZh.trimmingCharacters(in: .whitespacesAndNewlines)
            if !zh.isEmpty { return zh }
        }
        let en = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return en.isEmpty ? slug : en
    }

    func localizedDescription(locale: Locale) -> String {
        let isChinese = AppLocale.resolvedIdentifier(for: locale).hasPrefix("zh")
        if isChinese {
            let zh = descriptionZh.trimmingCharacters(in: .whitespacesAndNewlines)
            if !zh.isEmpty { return zh }
        }
        return description.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct ThemeMemberQuote: Codable, Equatable, Hashable, Sendable {
    let price: Double
    let previousClose: Double
    /// Change against `previousClose` in percent units (e.g. `2.4` means `+2.4%`).
    let changePercent: Double
    let sessionDateISO: String?
    let priceAsOf: Date?

    var changeFraction: Double {
        changePercent / 100.0
    }

    var isPositive: Bool {
        changePercent >= 0
    }
}

struct ThemeMember: Codable, Equatable, Hashable, Identifiable, Sendable {
    var id: String { symbol }

    let symbol: String
    let name: String
    let exchange: String
    let fractionable: Bool
    let note: String
    let checkedAt: Date?
    let quote: ThemeMemberQuote?

    var trimmedNote: String? {
        let value = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    func withQuote(_ quote: ThemeMemberQuote?) -> ThemeMember {
        ThemeMember(
            symbol: symbol,
            name: name,
            exchange: exchange,
            fractionable: fractionable,
            note: note,
            checkedAt: checkedAt,
            quote: quote
        )
    }
}

struct InvestmentThemeDetail: Codable, Equatable, Hashable, Sendable {
    let theme: InvestmentTheme
    let members: [ThemeMember]
    /// Version of the server's computed quotes this detail carries (`quotes_version`); nil from older servers and caches.
    var quotesVersion: Int64? = nil
}

/// A theme summary and the server version it was computed at. The app keeps one per theme
/// (`AppModel.themeQuotes`), the only place a theme summary is held.
struct VersionedThemeQuote: Equatable, Sendable {
    let version: Int64
    /// Nil while no member is priced.
    let quote: ThemeQuoteSummary?
}

/// A loaded theme detail: catalog entry and member quotes. Its summary is not held here but in
/// the theme quote store, so the list and the detail always show the same one.
struct ThemeDetailRecord: Equatable, Sendable {
    /// Catalog fields only; `quote` is always nil.
    var theme: InvestmentTheme
    var members: [ThemeMember]
    /// Server version of the member quotes.
    var version: Int64
}

/// The server's published themes and the version of the computed quotes they carry.
struct InvestmentThemeList: Equatable, Sendable {
    let themes: [InvestmentTheme]
    let quotesVersion: Int64
}

/// One frame of a server's `theme:<slug>` topic: the theme's summary and member quotes, computed
/// together. A full frame lists every member in display order; other frames list only members whose
/// quote changed (nil when a member lost its price). `removed` means the theme is no longer published.
struct ThemeDetailFrame: Equatable, Sendable {
    struct Member: Equatable, Sendable {
        let symbol: String
        let quote: ThemeMemberQuote?
    }

    /// Topic name prefix on the market WebSocket; the full name is `theme:<slug>`.
    static let topicPrefix = "theme"

    static func topicName(slug: String) -> String {
        "\(topicPrefix):\(slug)"
    }

    let version: Int64
    let full: Bool
    let slug: String
    let removed: Bool
    let quote: ThemeQuoteSummary?
    let members: [Member]
}

/// One frame of the server's `themes` topic on the market WebSocket.
///
/// A full frame lists every published theme in display order; themes it leaves out are gone.
/// Other frames list only themes whose summary changed. `version` orders frames and polled
/// responses alike: keep whichever is newer.
struct ThemeQuotesFrame: Equatable, Sendable {
    /// Topic name on the market WebSocket.
    static let topicName = "themes"

    struct Entry: Equatable, Sendable {
        let slug: String
        /// Nil when the theme has no priced member.
        let quote: ThemeQuoteSummary?
    }

    let version: Int64
    let full: Bool
    let themes: [Entry]
}

enum ThemeShelfSort: String, CaseIterable, Identifiable, Sendable {
    case gainers
    case losers
    /// The server's display order: editor-pinned themes first, then hottest first.
    case hot

    var id: String { rawValue }
}

enum ThemeDirectorySort: String, CaseIterable, Identifiable, Sendable {
    /// The server's display order: editor-pinned themes first, then hottest first.
    case hot
    case gainers
    case losers
    case breadth

    var id: String { rawValue }
}

// MARK: - Market Intelligence Domain Models (L1 Local Quant + L2/L3 Cloud Ready)

enum MarketIntelligenceEngineMode: String, Sendable {
    case localQuant
    case cloudAI
}

struct MarketPulseMover: Equatable, Hashable, Identifiable, Sendable {
    var id: String { slug }
    let slug: String
    let title: String
    let changeFraction: Double
    let isPositive: Bool
}

struct MarketPulseSnapshot: Equatable, Sendable {
    let generatedAt: Date
    let engineMode: MarketIntelligenceEngineMode
    let breadthSummary: String
    let summaryText: String
    let leadingTheme: MarketPulseMover?
    let laggingTheme: MarketPulseMover?
    let suggestedPrompts: [String]
}

struct PortfolioThemeExposure: Equatable, Hashable, Identifiable, Sendable {
    var id: String { theme.slug }
    let theme: InvestmentTheme
    let matchedSymbols: [String]
    let portfolioWeightFraction: Double
}

enum ThemeBriefMode: String, Codable, Equatable, Sendable {
    /// The theme moved notably this session; the brief explains why.
    case move
    /// The theme is quiet this session; the brief summarizes recent sector news.
    case summary

    /// Mirrors the server's thresholds so the local fallback picks the same mode.
    static func resolve(themeChangePercent: Double?, memberChangePercents: [Double]) -> ThemeBriefMode {
        if let change = themeChangePercent, abs(change) >= 1.5 { return .move }
        if memberChangePercents.contains(where: { abs($0) >= 4.0 }) { return .move }
        return .summary
    }
}

/// The part of the US trading day a server brief was written for.
enum ThemeBriefSlot: String, Codable, Equatable, Sendable {
    /// Before the regular open: overnight news and what to watch.
    case preMarket
    /// During the regular session: the live read.
    case intraday
    /// After the regular close: the recap of the day.
    case postMarket
}

struct ThemeBriefSource: Codable, Equatable, Hashable, Sendable {
    let headline: String
    let source: String
    let url: URL?
    let symbols: [String]
    let publishedAt: Date?
}

/// What the theme brief card shows. `analysis` is nil while no news-grounded
/// reading exists yet; the card then shows only the price-derived headline.
struct ThemeBriefSnapshot: Equatable, Sendable {
    let mode: ThemeBriefMode
    let headline: String
    let analysis: String?
    let watch: String?
    let sources: [ThemeBriefSource]
    let changePercent: Double?
    let generatedAt: Date?
    /// Nil for the local price-only fallback and for briefs written before slots existed.
    var slot: ThemeBriefSlot? = nil
    /// Supporting facts shown on the brief's detail screen; empty when the server sent none.
    var points: [String] = []
    var nextUpdateAt: Date? = nil
}

struct CloudMarketPulse: Codable, Equatable, Sendable {
    let sessionDateISO: String?
    let risingThemes: Int
    let totalThemes: Int
    let summaryEn: String
    let summaryZh: String
    let leadingSlug: String
    let laggingSlug: String
    let suggestedPromptsEn: [String]
    let suggestedPromptsZh: [String]
    let generatedAt: Date?
    // Everything below is nil for a pulse written before the server gathered
    // indices, flows and news, and for one decoded from an older cache.
    var slot: ThemeBriefSlot?
    var points: [MarketPulsePoint]?
    var indices: [MarketPulseIndex]?
    var inflows: [MarketPulseThemeFlow]?
    var outflows: [MarketPulseThemeFlow]?
    var leaders: [MarketPulseThemeNote]?
    var laggards: [MarketPulseThemeNote]?
    var news: [MarketPulseNews]?
    var watchEn: [String]?
    var watchZh: [String]?

    /// True when the pulse carries the structured read, not just a sentence.
    var hasDetail: Bool {
        !(points ?? []).isEmpty || !(indices ?? []).isEmpty || !(news ?? []).isEmpty
    }

    /// Upcoming items in the reader's language, falling back per item.
    func localizedWatch(locale: Locale) -> [String] {
        let isZh = AppLocale.resolvedIdentifier(for: locale).hasPrefix("zh")
        let en = watchEn ?? []
        let zh = watchZh ?? []
        return (0..<max(en.count, zh.count)).compactMap { index in
            MarketPulseText.pick(
                zh: index < zh.count ? zh[index] : "",
                en: index < en.count ? en[index] : "",
                isZh: isZh
            )
        }
    }

    func localizedSummary(locale: Locale) -> String {
        let isZh = AppLocale.resolvedIdentifier(for: locale).hasPrefix("zh")
        if isZh {
            let zh = summaryZh.trimmingCharacters(in: .whitespacesAndNewlines)
            if !zh.isEmpty { return zh }
        }
        return summaryEn.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func localizedSuggestedPrompts(locale: Locale) -> [String] {
        let isZh = AppLocale.resolvedIdentifier(for: locale).hasPrefix("zh")
        if isZh, !suggestedPromptsZh.isEmpty {
            return suggestedPromptsZh
        }
        return suggestedPromptsEn
    }
}

struct CloudThemeBrief: Codable, Equatable, Sendable {
    let slug: String
    let sessionDateISO: String?
    let driverEn: String
    let driverZh: String
    let breadthEn: String
    let breadthZh: String
    let riskEn: String
    let riskZh: String
    let generatedAt: Date?
    var mode: ThemeBriefMode?
    var changePercent: Double?
    var sources: [ThemeBriefSource] = []
    var slot: ThemeBriefSlot?
    /// Supporting facts for the detail screen, parallel by index.
    var pointsEn: [String]?
    var pointsZh: [String]?
    /// When the server is next scheduled to rewrite this brief; nil when its
    /// schedule is paused or the brief predates scheduling.
    var nextUpdateAt: Date?

    func toBriefSnapshot(locale: Locale) -> ThemeBriefSnapshot {
        let isZh = AppLocale.resolvedIdentifier(for: locale).hasPrefix("zh")
        func pick(_ zh: String, _ en: String) -> String {
            if isZh {
                let t = zh.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { return t }
            }
            return en.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let analysis = pick(breadthZh, breadthEn)
        let watch = pick(riskZh, riskEn)
        let zhPoints = (pointsZh ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let enPoints = (pointsEn ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return ThemeBriefSnapshot(
            mode: mode ?? .summary,
            headline: pick(driverZh, driverEn),
            analysis: analysis.isEmpty ? nil : analysis,
            watch: watch.isEmpty ? nil : watch,
            sources: sources,
            changePercent: changePercent,
            generatedAt: generatedAt,
            slot: slot,
            points: isZh && !zhPoints.isEmpty ? zhPoints : enPoints,
            nextUpdateAt: nextUpdateAt
        )
    }

    /// True when the brief was written against a session other than the one
    /// the quotes on screen belong to. The server rewrites it on the first
    /// request of a new session, so this state is short-lived.
    func isFromOtherSession(than quoteSessionDateISO: String?) -> Bool {
        guard let quoteSessionDateISO, let own = sessionDateISO else { return false }
        return own != quoteSessionDateISO
    }
}

/// When to ask the server for a theme brief again. The server writes briefs on
/// a schedule (before the open, every half hour in session, after the close)
/// and says when the next one is due, so the client waits for that moment
/// instead of polling against the live quote.
enum ThemeBriefRefreshPolicy {
    /// Poll interval while a brief is known to be on its way.
    static let pendingInterval: TimeInterval = 8
    /// Slack after the scheduled time: the server staggers one slot's themes
    /// and a generation takes a few seconds.
    static let scheduleSlack: TimeInterval = 45
    /// Longest idle wait, so a manual regeneration or a clock skew is picked
    /// up without reopening the screen.
    static let maxIdle: TimeInterval = 15 * 60
    /// Idle wait when the server gave no schedule (paused, or an older server).
    static let unscheduledIdle: TimeInterval = 5 * 60

    /// True while a newer brief than the one held is expected any moment:
    /// none exists yet, the session has rolled, or the slot being waited for
    /// (`awaitedSlotAt`) has passed and its brief has not landed.
    static func isPending(brief: CloudThemeBrief?, quoteSessionDateISO: String?, awaitedSlotAt: Date?) -> Bool {
        guard let brief else { return true }
        if brief.isFromOtherSession(than: quoteSessionDateISO) { return true }
        if let awaitedSlotAt {
            return (brief.generatedAt ?? .distantPast) < awaitedSlotAt
        }
        return false
    }

    /// How many quick polls to spend before settling for the brief held.
    static func pendingAttemptLimit(brief: CloudThemeBrief?) -> Int {
        brief == nil ? 8 : 6
    }

    /// How long to wait once nothing is pending.
    static func idleDelay(brief: CloudThemeBrief?, now: Date) -> TimeInterval {
        guard let next = brief?.nextUpdateAt else {
            return brief == nil ? 60 : unscheduledIdle
        }
        return min(max(next.timeIntervalSince(now) + scheduleSlack, pendingInterval), maxIdle)
    }
}

enum MarketCopilotActionDestination: Equatable, Hashable, Sendable {
    case theme(slug: String)
    case asset(symbol: String)
}

struct MarketCopilotAction: Equatable, Hashable, Identifiable, Sendable {
    let id = UUID()
    let title: String
    let destination: MarketCopilotActionDestination
}

struct MarketCopilotMessage: Equatable, Identifiable, Sendable {
    enum Role: String, Sendable {
        case user
        case assistant
    }

    let id: UUID
    let role: Role
    let text: String
    let createdAt: Date
    let actions: [MarketCopilotAction]

    init(
        id: UUID = UUID(),
        role: Role,
        text: String,
        createdAt: Date = Date(),
        actions: [MarketCopilotAction] = []
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.createdAt = createdAt
        self.actions = actions
    }
}

// MARK: - Market pulse detail

enum MarketPulseText {
    /// The text for the reader's language. A Chinese reader gets English when
    /// the Chinese is blank; other readers never get the Chinese text.
    static func pick(zh: String, en: String, isZh: Bool) -> String? {
        let zhText = zh.trimmingCharacters(in: .whitespacesAndNewlines)
        let enText = en.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = isZh && !zhText.isEmpty ? zhText : enText
        return text.isEmpty ? nil : text
    }
}

/// One takeaway on the pulse card, tagged with what it is about.
struct MarketPulsePoint: Codable, Equatable, Hashable, Sendable {
    enum Tag: String, Codable, Sendable {
        case index, flow, themes, news, event
    }

    let tag: Tag
    let textEn: String
    let textZh: String

    func text(locale: Locale) -> String? {
        MarketPulseText.pick(zh: textZh, en: textEn, isZh: AppLocale.resolvedIdentifier(for: locale).hasPrefix("zh"))
    }
}

/// A broad index through its ETF, as the pulse was written against it.
/// Percent fields are percentages (1.5 means 1.5%).
struct MarketPulseIndex: Codable, Equatable, Hashable, Identifiable, Sendable {
    var id: String { symbol }
    let symbol: String
    var changePercent: Double?
    var vsMA20Percent: Double?
    var netInflow: Double?
    var largeNetInflow: Double?
}

struct MarketPulseThemeFlow: Codable, Equatable, Hashable, Identifiable, Sendable {
    var id: String { slug }
    let slug: String
    let netInflow: Double
}

/// A leading or lagging theme with the reason from its own brief.
struct MarketPulseThemeNote: Codable, Equatable, Hashable, Identifiable, Sendable {
    var id: String { slug }
    let slug: String
    let changePercent: Double
    let reasonEn: String
    let reasonZh: String

    func reason(locale: Locale) -> String? {
        MarketPulseText.pick(zh: reasonZh, en: reasonEn, isZh: AppLocale.resolvedIdentifier(for: locale).hasPrefix("zh"))
    }
}

struct MarketPulseNews: Codable, Equatable, Hashable, Sendable {
    let source: ThemeBriefSource
    let whyEn: String
    let whyZh: String

    func why(locale: Locale) -> String? {
        MarketPulseText.pick(zh: whyZh, en: whyEn, isZh: AppLocale.resolvedIdentifier(for: locale).hasPrefix("zh"))
    }
}

// MARK: - Market temperature

/// The fifth of the 0 to 100 scale a temperature falls in.
enum MarketTemperatureLevel: String, Codable, Equatable, Sendable {
    case freezing, cold, mild, warm, hot

    init(score: Int) {
        switch score {
        case ..<20: self = .freezing
        case ..<40: self = .cold
        case ..<60: self = .mild
        case ..<80: self = .warm
        default: self = .hot
        }
    }
}

/// One dimension of the market temperature.
enum MarketTemperatureKind: String, Codable, Equatable, Sendable {
    case fear, trend, breadth, flow, options, haven
}

struct MarketTemperatureComponent: Codable, Equatable, Sendable, Identifiable {
    let kind: MarketTemperatureKind
    /// 0 (coldest) to 100 (hottest), on the same scale as the temperature.
    let score: Int
    /// The headline figure behind the score; its unit depends on `kind`.
    let value: Double?
    /// For `.fear`: the S&P 500's realized volatility stood in for the VIX.
    let usesRealizedVolatility: Bool

    var id: MarketTemperatureKind { kind }
}

struct MarketTemperaturePoint: Codable, Equatable, Sendable, Identifiable {
    /// Trading date in YYYY-MM-DD (America/New_York).
    let dateISO: String
    let score: Int

    var id: String { dateISO }
}

/// The server's reading of risk appetite in the US market: 0 is the coldest
/// (fear dominates), 100 the hottest. The score is arithmetic over the
/// components; only the reading text is written by a model.
struct CloudMarketTemperature: Codable, Equatable, Sendable {
    let sessionDateISO: String?
    let score: Int
    let level: MarketTemperatureLevel
    let previousScore: Int?
    let components: [MarketTemperatureComponent]
    let readingEn: String
    let readingZh: String
    let slot: ThemeBriefSlot?
    let generatedAt: Date?
    /// Closing score per trading day, oldest first; the last entry is the
    /// session of this reading. Empty until history has accrued.
    let history: [MarketTemperaturePoint]

    /// Empty when the server published the score without a reading.
    func localizedReading(locale: Locale) -> String {
        MarketPulseText.pick(
            zh: readingZh,
            en: readingEn,
            isZh: AppLocale.resolvedIdentifier(for: locale).hasPrefix("zh")
        ) ?? ""
    }
}
