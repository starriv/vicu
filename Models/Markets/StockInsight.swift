import Foundation

/// The figures a stock insight was written from. Percent fields are
/// percentages (1.5 means 1.5%); nil means the server had no value.
struct StockInsightMetrics: Equatable, Sendable {
    var price: Double?
    var changePercent: Double?
    var ma20: Double?
    var ma50: Double?
    var high20d: Double?
    var low20d: Double?
    var high60d: Double?
    var low60d: Double?
    var change5dPercent: Double?
    var change10dPercent: Double?
    var change30dPercent: Double?
    var changeHalfYearPercent: Double?
    var changeYtdPercent: Double?
    var upDownVolumeRatio: Double?
    var marketCap: Double?
    var peTtm: Double?
    var pb: Double?
    var dividendYieldPercent: Double?
    var turnoverRatePercent: Double?
    var volumeRatio: Double?
    var netInflow: Double?
    var largeNetInflow: Double?
}

/// The server's shared AI read on one stock, in both languages.
struct CloudStockInsight: Equatable, Sendable {
    let symbol: String
    let sessionDateISO: String?
    let slot: ThemeBriefSlot?
    let headlineEn: String
    let headlineZh: String
    let driversEn: String
    let driversZh: String
    let valuationEn: String
    let valuationZh: String
    let levelsEn: String
    let levelsZh: String
    let metrics: StockInsightMetrics
    let sources: [ThemeBriefSource]
    let generatedAt: Date?

    func snapshot(locale: Locale) -> StockInsightSnapshot {
        let isZh = AppLocale.resolvedIdentifier(for: locale).hasPrefix("zh")
        func pick(_ zh: String, _ en: String) -> String? {
            let zhText = zh.trimmingCharacters(in: .whitespacesAndNewlines)
            let enText = en.trimmingCharacters(in: .whitespacesAndNewlines)
            let text = isZh && !zhText.isEmpty ? zhText : (enText.isEmpty ? zhText : enText)
            return text.isEmpty ? nil : text
        }
        return StockInsightSnapshot(
            symbol: symbol,
            headline: pick(headlineZh, headlineEn) ?? "",
            drivers: pick(driversZh, driversEn),
            valuation: pick(valuationZh, valuationEn),
            levels: pick(levelsZh, levelsEn),
            metrics: metrics,
            sources: sources,
            slot: slot,
            generatedAt: generatedAt
        )
    }
}

/// What the insight card and its detail screen show, in one language.
struct StockInsightSnapshot: Equatable, Sendable {
    let symbol: String
    let headline: String
    /// Each section is nil when the server had nothing to say for it.
    let drivers: String?
    let valuation: String?
    let levels: String?
    let metrics: StockInsightMetrics
    let sources: [ThemeBriefSource]
    let slot: ThemeBriefSlot?
    let generatedAt: Date?
}

/// The server's answer for one symbol.
enum StockInsightFetch: Equatable, Sendable {
    /// An insight exists. `refreshing` is true when it is stale and a new one
    /// has been queued.
    case ready(CloudStockInsight, refreshing: Bool)
    /// None exists yet and one is being written; ask again shortly.
    case pending
    /// Nothing to show: no market data for the symbol, or generation is off
    /// or past its daily limit.
    case unavailable
}

/// How the client waits for an insight the server is writing. Insights are
/// written on demand, so there is no schedule to follow: the client polls
/// briefly after the server says one is on its way and then stops.
enum StockInsightRefreshPolicy {
    /// Gap between polls while an insight is being written.
    static let pollInterval: TimeInterval = 4
    /// Polls before giving up; a generation normally lands within a few of them.
    static let pollLimit = 12

    /// True when another poll is worthwhile after `attempts` polls: nothing
    /// has arrived yet, or the insight held is stale and being replaced.
    static func shouldPoll(after fetch: StockInsightFetch, attempts: Int) -> Bool {
        guard attempts < pollLimit else { return false }
        switch fetch {
        case .pending:
            return true
        case let .ready(_, refreshing):
            return refreshing
        case .unavailable:
            return false
        }
    }
}
