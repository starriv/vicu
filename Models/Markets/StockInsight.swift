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

/// One row of the price ladder on the insight card: a moving average or a
/// recent high or low, or the price itself.
struct StockInsightLevel: Equatable, Identifiable, Sendable {
    enum Kind: String, Sendable {
        case high60d, high20d, ma50, ma20, price, low20d, low60d
    }

    let kind: Kind
    let value: Double
    /// How far the level is from the price, in percent of the price: positive
    /// above it, negative below. Nil for the price row itself.
    let distancePercent: Double?

    var id: Kind { kind }
}

extension StockInsightMetrics {
    /// The price ladder: the nearest `perSide` levels above the price and the
    /// nearest `perSide` below it, highest first, with the price in between.
    /// Empty when the price or every level is missing. A 20-day extreme equal
    /// to the 60-day one is dropped, since the longer window says more.
    func keyLevels(perSide: Int = 2) -> [StockInsightLevel] {
        guard let price, price > 0 else { return [] }
        var candidates: [(StockInsightLevel.Kind, Double)] = []
        func add(_ kind: StockInsightLevel.Kind, _ value: Double?) {
            if let value, value > 0 { candidates.append((kind, value)) }
        }
        add(.high60d, high60d)
        if high20d != high60d { add(.high20d, high20d) }
        add(.ma50, ma50)
        add(.ma20, ma20)
        if low20d != low60d { add(.low20d, low20d) }
        add(.low60d, low60d)
        guard !candidates.isEmpty else { return [] }

        func level(_ kind: StockInsightLevel.Kind, _ value: Double) -> StockInsightLevel {
            StockInsightLevel(kind: kind, value: value, distancePercent: (value / price - 1) * 100)
        }
        let above = candidates.filter { $0.1 > price }.sorted { $0.1 < $1.1 }.prefix(perSide)
        let below = candidates.filter { $0.1 <= price }.sorted { $0.1 > $1.1 }.prefix(perSide)
        return above.reversed().map { level($0.0, $0.1) }
            + [StockInsightLevel(kind: .price, value: price, distancePercent: nil)]
            + below.map { level($0.0, $0.1) }
    }
}
