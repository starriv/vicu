import Foundation

protocol MarketsServicing: Sendable {
    func fetchMarketOverview(context: ActiveAccountContext) async throws -> MarketOverview
    func fetchMarketIndexQuotes(feed: AlpacaMarketDataFeed, context: ActiveAccountContext) async throws -> [MarketIndexQuote]
    func fetchAssets(assetClass: String?, context: ActiveAccountContext) async throws -> [AlpacaAsset]
    func fetchAsset(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaAsset
    func fetchAssetDetail(
        symbol: String,
        range: AssetChartRange,
        feed: AlpacaMarketDataFeed,
        context: ActiveAccountContext
    ) async throws -> AssetDetailSnapshot
    func fetchStockSnapshot(
        symbol: String,
        feed: AlpacaMarketDataFeed,
        context: ActiveAccountContext
    ) async throws -> AlpacaStockSnapshot?
    func fetchCurrentStockSnapshot(
        symbol: String,
        feed: AlpacaMarketDataFeed,
        context: ActiveAccountContext
    ) async throws -> AlpacaResolvedStockSnapshot
    func fetchLatestStockBar(
        symbol: String,
        feed: AlpacaMarketDataFeed,
        context: ActiveAccountContext
    ) async throws -> AlpacaMarketBar?
    func fetchHistoricalStockQuotes(
        symbol: String,
        feed: AlpacaMarketDataFeed,
        start: Date,
        end: Date,
        limit: Int,
        pageToken: String?,
        sort: AlpacaSortDirection,
        context: ActiveAccountContext
    ) async throws -> AlpacaStockQuotesPage
    func fetchOptionChain(
        symbol: String,
        feed: AlpacaOptionFeed,
        type: AlpacaOptionContractType?,
        expirationDate: String?,
        limit: Int,
        pageToken: String?,
        context: ActiveAccountContext
    ) async throws -> AlpacaOptionChainPage
    func fetchOptionSnapshots(
        symbols: [String],
        feed: AlpacaOptionFeed,
        limit: Int,
        pageToken: String?,
        context: ActiveAccountContext
    ) async throws -> AlpacaOptionSnapshotsPage
    func fetchOptionBars(
        symbol: String,
        range: AssetChartRange,
        feed: AlpacaOptionFeed,
        limit: Int,
        pageToken: String?,
        sort: AlpacaSortDirection,
        context: ActiveAccountContext
    ) async throws -> AlpacaOptionBarsPage
    func fetchOptionTrades(
        symbol: String,
        range: AssetChartRange,
        feed: AlpacaOptionFeed,
        limit: Int,
        pageToken: String?,
        sort: AlpacaSortDirection,
        context: ActiveAccountContext
    ) async throws -> AlpacaOptionTradesPage
    func fetchLatestOptionTrades(
        symbols: [String],
        feed: AlpacaOptionFeed,
        context: ActiveAccountContext
    ) async throws -> [String: AlpacaOptionTrade]
    func fetchOptionContracts(
        symbol: String,
        expirationDateGTE: String?,
        expirationDateLTE: String?,
        limit: Int,
        pageToken: String?,
        context: ActiveAccountContext
    ) async throws -> AlpacaOptionContractsPage
    func fetchNews(
        symbols: [String],
        start: Date?,
        end: Date?,
        limit: Int,
        pageToken: String?,
        context: ActiveAccountContext
    ) async throws -> AlpacaNewsPage
    func fetchMarketSymbols(symbols: [String], context: ActiveAccountContext) async throws -> [MarketActiveSymbol]
    func fetchMostActiveMarketSymbols(
        top: Int,
        sort: MarketMostActiveSort,
        context: ActiveAccountContext
    ) async throws -> [MarketActiveSymbol]
}

extension MarketsServicing {
    func fetchMarketAssets(context: ActiveAccountContext) async throws -> [AlpacaAsset] {
        try await fetchAssets(assetClass: "us_equity", context: context)
    }
}

struct MarketsService: MarketsServicing {
    private let alpaca: any AlpacaServicing
    private let vicuMarket: any VicuMarketServicing

    init(alpaca: any AlpacaServicing, vicuMarket: any VicuMarketServicing) {
        self.alpaca = alpaca
        self.vicuMarket = vicuMarket
    }

    func fetchMarketOverview(context: ActiveAccountContext) async throws -> MarketOverview {
        switch context.route {
        case .direct(let credentials):
            return try await alpaca.fetchMarketOverview(credentials: credentials)
        case .vicuManaged:
            return try await vicuMarket.fetchMarketOverview()
        }
    }

    func fetchMarketIndexQuotes(feed: AlpacaMarketDataFeed, context: ActiveAccountContext) async throws -> [MarketIndexQuote] {
        if context.usesVicuMarketData {
            return try await vicuMarket.fetchMarketIndexQuotes()
        }
        switch context.route {
        case .direct(let credentials):
            return try await alpaca.fetchMarketIndexQuotes(feed: feed, credentials: credentials)
        case .vicuManaged:
            return try await vicuMarket.fetchMarketIndexQuotes()
        }
    }

    func fetchAssets(assetClass: String?, context: ActiveAccountContext) async throws -> [AlpacaAsset] {
        switch context.route {
        case .direct(let credentials):
            return try await alpaca.fetchAssets(assetClass: assetClass, credentials: credentials)
        case .vicuManaged:
            return try await vicuMarket.fetchAssets(assetClass: assetClass)
        }
    }

    func fetchAsset(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaAsset {
        switch context.route {
        case .direct(let credentials):
            return try await alpaca.fetchAsset(symbolOrAssetID: symbolOrAssetID, credentials: credentials)
        case .vicuManaged:
            return try await vicuMarket.fetchAsset(symbolOrAssetID: symbolOrAssetID)
        }
    }

    func fetchAssetDetail(
        symbol: String,
        range: AssetChartRange,
        feed: AlpacaMarketDataFeed,
        context: ActiveAccountContext
    ) async throws -> AssetDetailSnapshot {
        if context.usesVicuMarketData {
            let detail = try await vicuMarket.fetchAssetDetail(symbol: symbol, range: range, feed: .vicuServer)
            // The direct-key quote fallback is a second network hop after the page data is
            // already here; cap it so a slow Alpaca call cannot delay first paint.
            let serverSnapshot = detail.stockSnapshot
            let filledSnapshot = await firstResult(within: .seconds(1)) {
                await fillMissingQuoteFromDirectIfNeeded(
                    serverSnapshot,
                    symbol: symbol,
                    feed: feed,
                    context: context
                )
            } ?? serverSnapshot
            return AssetDetailSnapshot(
                asset: detail.asset,
                stockSnapshot: filledSnapshot,
                bars: detail.bars,
                chartBaseline: detail.chartBaseline,
                range: detail.range,
                feed: detail.feed,
                sessionProgress: detail.sessionProgress,
                latestBar: detail.latestBar
            )
        }
        switch context.route {
        case .direct(let credentials):
            return try await alpaca.fetchAssetDetail(symbol: symbol, range: range, feed: feed, credentials: credentials)
        case .vicuManaged:
            return try await vicuMarket.fetchAssetDetail(symbol: symbol, range: range, feed: .vicuServer)
        }
    }

    func fetchStockSnapshot(
        symbol: String,
        feed: AlpacaMarketDataFeed,
        context: ActiveAccountContext
    ) async throws -> AlpacaStockSnapshot? {
        if context.usesVicuMarketData {
            let snapshot = try await vicuMarket.fetchStockSnapshot(symbol: symbol)
            return await fillMissingQuoteFromDirectIfNeeded(
                snapshot,
                symbol: symbol,
                feed: feed,
                context: context
            )
        }
        switch context.route {
        case .direct(let credentials):
            return try await alpaca.fetchStockSnapshot(symbol: symbol, feed: feed, credentials: credentials)
        case .vicuManaged:
            return try await vicuMarket.fetchStockSnapshot(symbol: symbol)
        }
    }

    func fetchCurrentStockSnapshot(
        symbol: String,
        feed: AlpacaMarketDataFeed,
        context: ActiveAccountContext
    ) async throws -> AlpacaResolvedStockSnapshot {
        if context.usesVicuMarketData {
            let resolved = try await vicuMarket.fetchCurrentStockSnapshot(symbol: symbol, feed: .vicuServer)
            let filledSnapshot = await fillMissingQuoteFromDirectIfNeeded(
                resolved.snapshot,
                symbol: symbol,
                feed: feed,
                context: context
            )
            return AlpacaResolvedStockSnapshot(
                snapshot: filledSnapshot,
                feed: resolved.feed,
                activeSession: resolved.activeSession,
                latestBar: resolved.latestBar
            )
        }
        switch context.route {
        case .direct(let credentials):
            return try await alpaca.fetchCurrentStockSnapshot(symbol: symbol, feed: feed, credentials: credentials)
        case .vicuManaged:
            return try await vicuMarket.fetchCurrentStockSnapshot(symbol: symbol, feed: .vicuServer)
        }
    }

    func fetchLatestStockBar(
        symbol: String,
        feed: AlpacaMarketDataFeed,
        context: ActiveAccountContext
    ) async throws -> AlpacaMarketBar? {
        if context.usesVicuMarketData {
            return try await vicuMarket.fetchLatestStockBar(symbol: symbol)
        }
        switch context.route {
        case .direct(let credentials):
            return try await alpaca.fetchLatestStockBar(symbol: symbol, feed: feed, credentials: credentials)
        case .vicuManaged:
            return try await vicuMarket.fetchLatestStockBar(symbol: symbol)
        }
    }

    func fetchHistoricalStockQuotes(
        symbol: String,
        feed: AlpacaMarketDataFeed,
        start: Date,
        end: Date,
        limit: Int,
        pageToken: String?,
        sort: AlpacaSortDirection,
        context: ActiveAccountContext
    ) async throws -> AlpacaStockQuotesPage {
        switch context.route {
        case .direct(let credentials):
            return try await alpaca.fetchHistoricalStockQuotes(
                symbol: symbol,
                feed: Self.directFallbackFeed(for: feed),
                start: start,
                end: end,
                limit: limit,
                pageToken: pageToken,
                sort: sort,
                credentials: credentials
            )
        case .vicuManaged:
            throw BrokerError.unsupportedCapability(
                L10n.VicuOAuth.featureUnsupportedInManaged(locale: AppLocale.current)
            )
        }
    }

    func fetchOptionChain(
        symbol: String,
        feed: AlpacaOptionFeed,
        type: AlpacaOptionContractType?,
        expirationDate: String?,
        limit: Int,
        pageToken: String?,
        context: ActiveAccountContext
    ) async throws -> AlpacaOptionChainPage {
        switch context.route {
        case .direct(let credentials):
            return try await alpaca.fetchOptionChain(
                symbol: symbol,
                feed: feed,
                type: type,
                expirationDate: expirationDate,
                limit: limit,
                pageToken: pageToken,
                credentials: credentials
            )
        case .vicuManaged:
            return try await vicuMarket.fetchOptionChain(
                symbol: symbol,
                type: type,
                expirationDate: expirationDate,
                limit: limit,
                pageToken: pageToken
            )
        }
    }

    func fetchOptionSnapshots(
        symbols: [String],
        feed: AlpacaOptionFeed,
        limit: Int,
        pageToken: String?,
        context: ActiveAccountContext
    ) async throws -> AlpacaOptionSnapshotsPage {
        switch context.route {
        case .direct(let credentials):
            return try await alpaca.fetchOptionSnapshots(
                symbols: symbols,
                feed: feed,
                limit: limit,
                pageToken: pageToken,
                credentials: credentials
            )
        case .vicuManaged:
            return try await vicuMarket.fetchOptionSnapshots(symbols: symbols)
        }
    }

    func fetchOptionBars(
        symbol: String,
        range: AssetChartRange,
        feed: AlpacaOptionFeed,
        limit: Int,
        pageToken: String?,
        sort: AlpacaSortDirection,
        context: ActiveAccountContext
    ) async throws -> AlpacaOptionBarsPage {
        switch context.route {
        case .direct(let credentials):
            return try await alpaca.fetchOptionBars(
                symbol: symbol,
                range: range,
                feed: feed,
                limit: limit,
                pageToken: pageToken,
                sort: sort,
                credentials: credentials
            )
        case .vicuManaged:
            throw BrokerError.unsupportedCapability(
                L10n.VicuOAuth.featureUnsupportedInManaged(locale: AppLocale.current)
            )
        }
    }

    func fetchOptionTrades(
        symbol: String,
        range: AssetChartRange,
        feed: AlpacaOptionFeed,
        limit: Int,
        pageToken: String?,
        sort: AlpacaSortDirection,
        context: ActiveAccountContext
    ) async throws -> AlpacaOptionTradesPage {
        switch context.route {
        case .direct(let credentials):
            return try await alpaca.fetchOptionTrades(
                symbol: symbol,
                range: range,
                feed: feed,
                limit: limit,
                pageToken: pageToken,
                sort: sort,
                credentials: credentials
            )
        case .vicuManaged:
            throw BrokerError.unsupportedCapability(
                L10n.VicuOAuth.featureUnsupportedInManaged(locale: AppLocale.current)
            )
        }
    }

    func fetchLatestOptionTrades(
        symbols: [String],
        feed: AlpacaOptionFeed,
        context: ActiveAccountContext
    ) async throws -> [String: AlpacaOptionTrade] {
        switch context.route {
        case .direct(let credentials):
            return try await alpaca.fetchLatestOptionTrades(symbols: symbols, feed: feed, credentials: credentials)
        case .vicuManaged:
            return try await vicuMarket.fetchLatestOptionTrades(symbols: symbols)
        }
    }

    func fetchOptionContracts(
        symbol: String,
        expirationDateGTE: String?,
        expirationDateLTE: String?,
        limit: Int,
        pageToken: String?,
        context: ActiveAccountContext
    ) async throws -> AlpacaOptionContractsPage {
        switch context.route {
        case .direct(let credentials):
            return try await alpaca.fetchOptionContracts(
                symbol: symbol,
                expirationDateGTE: expirationDateGTE,
                expirationDateLTE: expirationDateLTE,
                limit: limit,
                pageToken: pageToken,
                credentials: credentials
            )
        case .vicuManaged:
            let expiries = try await vicuMarket.fetchOptionExpirations(symbol: symbol)
            let filtered = expiries.filter { date in
                if let gte = expirationDateGTE, !gte.isEmpty, date < gte { return false }
                if let lte = expirationDateLTE, !lte.isEmpty, date > lte { return false }
                return true
            }
            let normalized = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let contracts = filtered.map { expiry in
                AlpacaOptionContract(
                    contractID: "\(normalized)-\(expiry)",
                    symbol: "\(normalized)-\(expiry)",
                    name: nil,
                    status: "active",
                    expirationDate: expiry,
                    rootSymbol: normalized,
                    underlyingSymbol: normalized,
                    type: nil,
                    strikePrice: nil
                )
            }
            return AlpacaOptionContractsPage(contracts: contracts, nextPageToken: nil)
        }
    }

    func fetchNews(
        symbols: [String],
        start: Date?,
        end: Date?,
        limit: Int,
        pageToken: String?,
        context: ActiveAccountContext
    ) async throws -> AlpacaNewsPage {
        switch context.route {
        case .direct(let credentials):
            return try await alpaca.fetchNews(
                symbols: symbols,
                start: start,
                end: end,
                limit: limit,
                pageToken: pageToken,
                credentials: credentials
            )
        case .vicuManaged:
            return AlpacaNewsPage(articles: [], nextPageToken: nil)
        }
    }

    func fetchMarketSymbols(symbols: [String], context: ActiveAccountContext) async throws -> [MarketActiveSymbol] {
        if context.usesVicuMarketData {
            return try await vicuMarket.fetchMarketSymbols(symbols: symbols)
        }
        switch context.route {
        case .direct(let credentials):
            return try await alpaca.fetchMarketSymbols(symbols: symbols, credentials: credentials)
        case .vicuManaged:
            return try await vicuMarket.fetchMarketSymbols(symbols: symbols)
        }
    }

    func fetchMostActiveMarketSymbols(
        top: Int,
        sort: MarketMostActiveSort,
        context: ActiveAccountContext
    ) async throws -> [MarketActiveSymbol] {
        switch context.route {
        case .direct(let credentials):
            return try await alpaca.fetchMostActiveMarketSymbols(top: top, sort: sort, credentials: credentials)
        case .vicuManaged:
            return try await vicuMarket.fetchMostActiveMarketSymbols(top: top, sort: sort)
        }
    }

    private func fillMissingQuoteFromDirectIfNeeded(
        _ snapshot: AlpacaStockSnapshot?,
        symbol: String,
        feed: AlpacaMarketDataFeed,
        context: ActiveAccountContext
    ) async -> AlpacaStockSnapshot? {
        if Self.hasValidQuote(snapshot?.latestQuote) {
            return snapshot
        }
        guard case .direct(let credentials) = context.route else {
            return snapshot
        }
        let fallbackFeed = Self.directFallbackFeed(for: feed)
        guard let directQuote = (try? await alpaca.fetchStockSnapshot(
            symbol: symbol,
            feed: fallbackFeed,
            credentials: credentials
        ))?.latestQuote,
              Self.hasValidQuote(directQuote)
        else {
            return snapshot
        }
        return (snapshot ?? .empty).withLatestQuote(directQuote)
    }

    private static func hasValidQuote(_ quote: AlpacaStockQuote?) -> Bool {
        guard let quote else { return false }
        let hasBid = quote.bidPrice.map { $0.isFinite && $0 > 0 } ?? false
        let hasAsk = quote.askPrice.map { $0.isFinite && $0 > 0 } ?? false
        return hasBid || hasAsk
    }

    private static func directFallbackFeed(for feed: AlpacaMarketDataFeed) -> AlpacaMarketDataFeed {
        feed == .vicuServer ? .iex : feed
    }
}
