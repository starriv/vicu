import Foundation

protocol VicuMarketServicing: Sendable {
    func fetchMarketOverview() async throws -> MarketOverview
    func fetchMarketIndexQuotes() async throws -> [MarketIndexQuote]
    func fetchAssets(assetClass: String?) async throws -> [AlpacaAsset]
    func fetchAsset(symbolOrAssetID: String) async throws -> AlpacaAsset
    func fetchAssetDetail(symbol: String, range: AssetChartRange, feed: AlpacaMarketDataFeed) async throws -> AssetDetailSnapshot
    func fetchStockSnapshot(symbol: String) async throws -> AlpacaStockSnapshot?
    func fetchCurrentStockSnapshot(symbol: String, feed: AlpacaMarketDataFeed) async throws -> AlpacaResolvedStockSnapshot
    func fetchLatestStockBar(symbol: String) async throws -> AlpacaMarketBar?
    func fetchHistoricalStockQuotes(symbol: String, limit: Int) async throws -> AlpacaStockQuotesPage
    func fetchOptionChain(
        symbol: String,
        type: AlpacaOptionContractType?,
        expirationDate: String?,
        limit: Int,
        pageToken: String?
    ) async throws -> AlpacaOptionChainPage
    func fetchOptionSnapshots(symbols: [String], limit: Int) async throws -> AlpacaOptionSnapshotsPage
    func fetchLatestOptionTrades(symbols: [String]) async throws -> [String: AlpacaOptionTrade]
    func fetchOptionExpirations(symbol: String) async throws -> [String]
    func fetchOptionContracts(
        symbol: String,
        expirationDateGTE: String?,
        expirationDateLTE: String?
    ) async throws -> AlpacaOptionContractsPage
    func fetchMarketSymbols(symbols: [String]) async throws -> [MarketActiveSymbol]
    func fetchMostActiveMarketSymbols(top: Int, sort: MarketMostActiveSort) async throws -> [MarketActiveSymbol]
}

extension VicuMarketServicing {
    func fetchAssets() async throws -> [AlpacaAsset] {
        try await fetchAssets(assetClass: nil)
    }

    func fetchOptionSnapshots(symbols: [String]) async throws -> AlpacaOptionSnapshotsPage {
        try await fetchOptionSnapshots(symbols: symbols, limit: 100)
    }
}

/// Adapts `vicu.app.v1.MarketService` RPCs to Vicu's unified market domain models so pure OAuth
/// (`vicuManaged`) users have full market, chart, search, and option-chain functionality without local API keys.
struct VicuMarketClient: VicuMarketServicing {
    private static let indexProxies: [(title: String, symbol: String)] = [
        ("S&P 500", "SPY"),
        ("Nasdaq 100", "QQQ"),
        ("Dow", "DIA")
    ]

    private static let curatedCatalog: [(symbol: String, companyName: String, exchange: String)] = [
        ("NVDA", "NVIDIA Corporation", "NASDAQ"),
        ("AAPL", "Apple Inc.", "NASDAQ"),
        ("MSFT", "Microsoft Corporation", "NASDAQ"),
        ("GOOG", "Alphabet Inc.", "NASDAQ"),
        ("GOOGL", "Alphabet Inc. Class A", "NASDAQ"),
        ("AMZN", "Amazon.com, Inc.", "NASDAQ"),
        ("META", "Meta Platforms, Inc.", "NASDAQ"),
        ("AVGO", "Broadcom Inc.", "NASDAQ"),
        ("TSLA", "Tesla, Inc.", "NASDAQ"),
        ("TSM", "Taiwan Semiconductor Manufacturing", "NYSE"),
        ("BRK.B", "Berkshire Hathaway Inc.", "NYSE"),
        ("AMD", "Advanced Micro Devices, Inc.", "NASDAQ"),
        ("NFLX", "Netflix, Inc.", "NASDAQ"),
        ("LLY", "Eli Lilly and Company", "NYSE"),
        ("JPM", "JPMorgan Chase & Co.", "NYSE"),
        ("V", "Visa Inc.", "NYSE"),
        ("COST", "Costco Wholesale Corporation", "NASDAQ"),
        ("PLTR", "Palantir Technologies Inc.", "NASDAQ"),
        ("COIN", "Coinbase Global, Inc.", "NASDAQ"),
        ("SPY", "SPDR S&P 500 ETF Trust", "ARCA"),
        ("QQQ", "Invesco QQQ Trust", "NASDAQ"),
        ("DIA", "SPDR Dow Jones Industrial Average ETF", "ARCA"),
        ("IWM", "iShares Russell 2000 ETF", "ARCA"),
        ("VOO", "Vanguard S&P 500 ETF", "ARCA"),
        ("VTI", "Vanguard Total Stock Market ETF", "ARCA"),
        ("SOXX", "iShares Semiconductor ETF", "NASDAQ"),
        ("SMH", "VanEck Semiconductor ETF", "NASDAQ"),
        ("TLT", "iShares 20+ Year Treasury Bond ETF", "NASDAQ"),
        ("GLD", "SPDR Gold Shares", "ARCA")
    ]

    let connect: VicuConnectTransport

    init(connect: VicuConnectTransport) {
        self.connect = connect
    }

    func fetchMarketOverview() async throws -> MarketOverview {
        let now = connect.signer.clock.serverNow()
        let schedule = Self.synthesizedMarketSchedule(now: now)
        let leaderEntries = Array(Self.curatedCatalog.prefix(10))
        let symbols = Array(Set(Self.indexProxies.map(\.symbol) + leaderEntries.map(\.symbol)))

        let quotesBySymbol = try await getQuotesBySymbol(symbols)
        let indexQuotes = Self.indexProxies.map { proxy in
            Self.toIndexQuote(title: proxy.title, symbol: proxy.symbol, quote: quotesBySymbol[proxy.symbol])
        }
        let leaders = leaderEntries.map { entry in
            Self.toMarketActiveSymbol(
                symbol: entry.symbol,
                companyName: entry.companyName,
                quote: quotesBySymbol[entry.symbol]
            )
        }

        return MarketOverview(
            clock: schedule.clock,
            calendar: schedule.calendar,
            overnightCalendar: [],
            indexQuotes: indexQuotes,
            gainers: [],
            losers: [],
            mostActive: leaders
        )
    }

    func fetchMarketIndexQuotes() async throws -> [MarketIndexQuote] {
        let symbols = Self.indexProxies.map(\.symbol)
        let quotesBySymbol = try await getQuotesBySymbol(symbols)
        return Self.indexProxies.map { proxy in
            Self.toIndexQuote(title: proxy.title, symbol: proxy.symbol, quote: quotesBySymbol[proxy.symbol])
        }
    }

    func fetchAssets(assetClass: String? = nil) async throws -> [AlpacaAsset] {
        if let assetClass, !assetClass.isEmpty, assetClass.lowercased() != "us_equity" {
            return []
        }
        return Self.curatedCatalog.map { item in
            AlpacaAsset(
                id: item.symbol,
                assetClass: "us_equity",
                exchange: item.exchange,
                symbol: item.symbol,
                name: item.companyName,
                status: "active",
                tradable: true,
                marginable: true,
                maintenanceMarginRequirement: nil,
                marginRequirementLong: nil,
                marginRequirementShort: nil,
                shortable: true,
                easyToBorrow: true,
                borrowStatus: nil,
                fractionable: true,
                attributes: ["fractional_eh_enabled", "has_options"]
            )
        }
    }

    func fetchAsset(symbolOrAssetID: String) async throws -> AlpacaAsset {
        let symbol = Self.normalizedSymbol(symbolOrAssetID)
        guard !symbol.isEmpty else {
            throw APIClientError.invalidURL
        }

        let response: GetStaticInfoResponseDTO? = try? await connect.post(
            path: APIPaths.VicuServer.Market.getStaticInfo,
            body: SymbolsRequestDTO(symbols: [symbol]),
            auth: .requiredAppSession
        )

        let info = response?.infos.first
        let fallbackEntry = Self.curatedCatalog.first { $0.symbol == symbol }
        let resolvedName: String? = if AppLocale.resolvedIdentifier(for: AppLocale.current).hasPrefix("zh") {
            VicuProtoJSON.nonEmptyString(info?.nameCn)
                ?? VicuProtoJSON.nonEmptyString(info?.nameEn)
                ?? fallbackEntry?.companyName
        } else {
            VicuProtoJSON.nonEmptyString(info?.nameEn)
                ?? VicuProtoJSON.nonEmptyString(info?.nameCn)
                ?? fallbackEntry?.companyName
        }

        return AlpacaAsset(
            id: symbol,
            assetClass: "us_equity",
            exchange: VicuProtoJSON.nonEmptyString(info?.exchange) ?? fallbackEntry?.exchange ?? "NASDAQ",
            symbol: symbol,
            name: resolvedName,
            status: "active",
            tradable: true,
            marginable: true,
            maintenanceMarginRequirement: nil,
            marginRequirementLong: nil,
            marginRequirementShort: nil,
            shortable: true,
            easyToBorrow: true,
            borrowStatus: nil,
            fractionable: true,
            attributes: ["fractional_eh_enabled", "has_options"]
        )
    }

    func fetchAssetDetail(
        symbol: String,
        range: AssetChartRange,
        feed: AlpacaMarketDataFeed
    ) async throws -> AssetDetailSnapshot {
        let normalized = Self.normalizedSymbol(symbol)
        let now = connect.signer.clock.serverNow()
        let schedule = Self.synthesizedMarketSchedule(now: now)

        async let assetTask = fetchAsset(symbolOrAssetID: normalized)
        async let quoteResultTask: Result<[String: VicuStockQuoteDTO], Error> = {
            do {
                return .success(try await getQuotesBySymbol([normalized]))
            } catch {
                return .failure(error)
            }
        }()
        async let barsResultTask: Result<[AlpacaMarketBar], Error> = {
            do {
                return .success(try await fetchCandlesticks(symbol: normalized, range: range, now: now))
            } catch {
                return .failure(error)
            }
        }()
        // Bid/ask is a nice-to-have on first paint: the depth poll and the supplemental
        // refresh deliver it moments later, so never let a slow depth call hold the page.
        async let depthQuoteTask: AlpacaStockQuote? = firstResult(within: .seconds(1)) {
            try? await fetchLatestDepthQuote(symbol: normalized)
        }

        let asset = try await assetTask
        let quoteResult = await quoteResultTask
        let barsResult = await barsResultTask
        let depthQuote = await depthQuoteTask

        let quote: VicuStockQuoteDTO?
        let quoteError: Error?
        switch quoteResult {
        case .success(let bySymbol):
            quote = bySymbol[normalized]
            quoteError = nil
        case .failure(let error):
            quote = nil
            quoteError = error
        }

        let bars: [AlpacaMarketBar]
        let barsError: Error?
        switch barsResult {
        case .success(let loadedBars):
            bars = loadedBars
            barsError = nil
        case .failure(let error):
            bars = []
            barsError = error
        }

        // Fail only when the bars request itself failed and no quote is available.
        // An empty-but-successful bars response (pre-open, holiday) still renders
        // the asset metadata instead of an error.
        if quote == nil, let barsError {
            throw barsError
        }

        let stockSnapshot: AlpacaStockSnapshot? = if let quote {
            quote.toAlpacaStockSnapshot(latestQuote: depthQuote)
        } else if let depthQuote {
            AlpacaStockSnapshot.empty.withLatestQuote(depthQuote)
        } else {
            nil
        }

        let activeInterval = MarketSessionSchedule.activeInterval(at: now, in: schedule.calendar)
        let progress = activeInterval.map {
            MarketSessionSchedule.progress(for: $0, in: schedule.calendar, at: now)
        }
        let baseline: Double? = if range == .oneDay {
            quote?.prevClose ?? bars.first?.open
        } else {
            bars.first?.close ?? quote?.prevClose
        }

        return AssetDetailSnapshot(
            asset: asset,
            stockSnapshot: stockSnapshot,
            bars: bars,
            chartBaseline: baseline,
            range: range,
            feed: .vicuServer,
            sessionProgress: progress,
            latestBar: bars.last
        )
    }

    func fetchStockSnapshot(symbol: String) async throws -> AlpacaStockSnapshot? {
        let normalized = Self.normalizedSymbol(symbol)
        guard !normalized.isEmpty else { return nil }
        async let quotesTask = getQuotesBySymbol([normalized])
        async let depthQuoteTask: AlpacaStockQuote? = try? await fetchLatestDepthQuote(symbol: normalized)
        let quotes = try await quotesTask
        let depthQuote = await depthQuoteTask
        if let quote = quotes[normalized] {
            return quote.toAlpacaStockSnapshot(latestQuote: depthQuote)
        }
        return depthQuote.map { AlpacaStockSnapshot.empty.withLatestQuote($0) }
    }

    func fetchCurrentStockSnapshot(
        symbol: String,
        feed: AlpacaMarketDataFeed
    ) async throws -> AlpacaResolvedStockSnapshot {
        let normalized = Self.normalizedSymbol(symbol)
        let now = connect.signer.clock.serverNow()
        let schedule = Self.synthesizedMarketSchedule(now: now)
        let snapshot = try? await fetchStockSnapshot(symbol: normalized)
        return AlpacaResolvedStockSnapshot(
            snapshot: snapshot,
            feed: .vicuServer,
            activeSession: schedule.clock.activeSession,
            latestBar: snapshot?.minuteBar ?? snapshot?.dailyBar
        )
    }

    func fetchLatestStockBar(symbol: String) async throws -> AlpacaMarketBar? {
        let normalized = Self.normalizedSymbol(symbol)
        guard !normalized.isEmpty else { return nil }
        let quotes = try await getQuotesBySymbol([normalized])
        return quotes[normalized]?.toAlpacaStockSnapshot().dailyBar
    }

    func fetchHistoricalStockQuotes(symbol: String, limit: Int) async throws -> AlpacaStockQuotesPage {
        let normalized = Self.normalizedSymbol(symbol)
        guard !normalized.isEmpty else {
            return AlpacaStockQuotesPage(quotes: [], nextPageToken: nil)
        }
        guard let quote = try await fetchLatestDepthQuote(symbol: normalized) else {
            return AlpacaStockQuotesPage(quotes: [], nextPageToken: nil)
        }
        return AlpacaStockQuotesPage(quotes: [quote], nextPageToken: nil)
    }

    private func fetchLatestDepthQuote(symbol: String) async throws -> AlpacaStockQuote? {
        let normalized = Self.normalizedSymbol(symbol)
        guard !normalized.isEmpty else {
            return nil
        }
        let response: VicuDepthResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Market.getDepth,
            body: VicuSingleSymbolRequestDTO(symbol: normalized),
            auth: .requiredAppSession
        )
        let timestamp = VicuProtoJSON.formatTimestamp(connect.signer.clock.serverNow())
        return response.toBestStockQuote(symbol: normalized, timestamp: timestamp)
    }

    func fetchOptionChain(
        symbol: String,
        type: AlpacaOptionContractType?,
        expirationDate: String?,
        limit: Int,
        pageToken: String?
    ) async throws -> AlpacaOptionChainPage {
        let normalized = Self.normalizedSymbol(symbol)
        guard !normalized.isEmpty else {
            return AlpacaOptionChainPage(snapshots: [], nextPageToken: nil)
        }

        let resolvedExpiry: String?
        if let expirationDate, !expirationDate.isEmpty {
            resolvedExpiry = expirationDate
        } else {
            let expiries: GetOptionChainExpiriesResponseDTO = try await connect.post(
                path: APIPaths.VicuServer.Market.getOptionChainExpiries,
                body: VicuSingleSymbolRequestDTO(symbol: normalized),
                auth: .requiredAppSession
            )
            resolvedExpiry = expiries.expiryDates.first
        }

        guard let expiry = resolvedExpiry, !expiry.isEmpty else {
            return AlpacaOptionChainPage(snapshots: [], nextPageToken: nil)
        }

        let offset = pageToken.flatMap(Int.init) ?? 0
        let chainResponse: GetOptionChainResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Market.getOptionChain,
            body: GetOptionChainRequestDTO(
                symbol: normalized,
                expiryDate: expiry,
                standardOnly: false,
                offset: max(0, offset),
                limit: min(max(limit, 1), 250)
            ),
            auth: .requiredAppSession
        )

        let filteredContracts = chainResponse.contracts.filter { contract in
            guard let type else { return true }
            return switch type {
            case .call: contract.direction == "OPTION_DIRECTION_CALL"
            case .put: contract.direction == "OPTION_DIRECTION_PUT"
            }
        }

        let quoteSymbols = Array(filteredContracts.prefix(100)).map(\.symbol).filter { !$0.isEmpty }
        var quotesByOcc: [String: VicuOptionQuoteDTO] = [:]
        if !quoteSymbols.isEmpty,
           let quotesResponse: GetOptionQuotesResponseDTO = try? await connect.post(
               path: APIPaths.VicuServer.Market.getOptionQuotes,
               body: SymbolsRequestDTO(symbols: quoteSymbols),
               auth: .requiredAppSession
           ) {
            for q in quotesResponse.quotes {
                let key = VicuProtoJSON.nonEmptyString(q.occSymbol) ?? q.symbol
                quotesByOcc[key] = q
            }
        }

        let snapshots = filteredContracts.compactMap { contract -> AlpacaOptionSnapshot? in
            let occ = VicuProtoJSON.nonEmptyString(contract.occSymbol) ?? contract.symbol
            guard !occ.isEmpty else { return nil }
            let quote = quotesByOcc[occ] ?? quotesByOcc[contract.symbol]
            return Self.makeOptionSnapshot(contractSymbol: occ, quote: quote)
        }

        let nextToken = chainResponse.nextOffset > 0 ? String(chainResponse.nextOffset) : nil
        return AlpacaOptionChainPage(snapshots: snapshots, nextPageToken: nextToken)
    }

    func fetchOptionSnapshots(symbols: [String], limit: Int) async throws -> AlpacaOptionSnapshotsPage {
        let normalized = symbols
            .map(Self.normalizedSymbol)
            .filter { !$0.isEmpty }
        guard !normalized.isEmpty else {
            return AlpacaOptionSnapshotsPage(snapshots: [], nextPageToken: nil)
        }

        let response: GetOptionQuotesResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Market.getOptionQuotes,
            body: SymbolsRequestDTO(symbols: Array(normalized.prefix(min(max(limit, 1), 100)))),
            auth: .requiredAppSession
        )
        let snapshots = response.quotes.map { quote in
            let occ = VicuProtoJSON.nonEmptyString(quote.occSymbol) ?? quote.symbol
            return Self.makeOptionSnapshot(contractSymbol: occ, quote: quote)
        }
        return AlpacaOptionSnapshotsPage(snapshots: snapshots, nextPageToken: nil)
    }

    func fetchLatestOptionTrades(symbols: [String]) async throws -> [String: AlpacaOptionTrade] {
        let page = try await fetchOptionSnapshots(symbols: symbols, limit: 100)
        var result: [String: AlpacaOptionTrade] = [:]
        for snapshot in page.snapshots {
            if let trade = snapshot.latestTrade {
                result[snapshot.contractSymbol] = trade
            }
        }
        return result
    }

    func fetchOptionExpirations(symbol: String) async throws -> [String] {
        let normalized = Self.normalizedSymbol(symbol)
        guard !normalized.isEmpty else { return [] }
        let response: GetOptionChainExpiriesResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Market.getOptionChainExpiries,
            body: VicuSingleSymbolRequestDTO(symbol: normalized),
            auth: .requiredAppSession
        )
        return response.expiryDates.sorted()
    }

    func fetchOptionContracts(
        symbol: String,
        expirationDateGTE: String?,
        expirationDateLTE: String?
    ) async throws -> AlpacaOptionContractsPage {
        let normalized = Self.normalizedSymbol(symbol)
        guard !normalized.isEmpty else {
            return AlpacaOptionContractsPage(contracts: [], nextPageToken: nil)
        }

        let response: GetOptionChainExpiriesResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Market.getOptionChainExpiries,
            body: VicuSingleSymbolRequestDTO(symbol: normalized),
            auth: .requiredAppSession
        )

        let contracts = response.expiryDates
            .filter { date in
                if let gte = expirationDateGTE, date < gte { return false }
                if let lte = expirationDateLTE, date > lte { return false }
                return true
            }
            .map { expiry in
                AlpacaOptionContract(
                    contractID: "\(normalized)-\(expiry)",
                    symbol: normalized,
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

    func fetchMarketSymbols(symbols: [String]) async throws -> [MarketActiveSymbol] {
        let normalized = Array(Set(symbols.map(Self.normalizedSymbol).filter { !$0.isEmpty }))
        guard !normalized.isEmpty else { return [] }
        let quotesBySymbol = try await getQuotesBySymbol(Array(normalized.prefix(100)))
        return normalized.compactMap { symbol in
            guard let quote = quotesBySymbol[symbol] else { return nil }
            let name = Self.curatedCatalog.first(where: { $0.symbol == symbol })?.companyName
            return Self.toMarketActiveSymbol(symbol: symbol, companyName: name, quote: quote)
        }
    }

    func fetchMostActiveMarketSymbols(top: Int, sort: MarketMostActiveSort) async throws -> [MarketActiveSymbol] {
        let entries = Array(Self.curatedCatalog.prefix(min(max(top, 1), Self.curatedCatalog.count)))
        // The ranking source is the local curated catalog, so a quote failure only
        // drops prices/volume; the discovery list itself stays usable.
        let quotesBySymbol: [String: VicuStockQuoteDTO]
        do {
            quotesBySymbol = try await getQuotesBySymbol(entries.map(\.symbol))
        } catch where error.isRequestCancellation {
            throw error
        } catch {
            quotesBySymbol = [:]
        }
        let items = entries.map { entry in
            Self.toMarketActiveSymbol(
                symbol: entry.symbol,
                companyName: entry.companyName,
                quote: quotesBySymbol[entry.symbol]
            )
        }
        return items.sorted { lhs, rhs in
            (lhs.volume ?? 0) > (rhs.volume ?? 0)
        }
    }

    // MARK: - Private Helpers

    private func getQuotesBySymbol(_ symbols: [String]) async throws -> [String: VicuStockQuoteDTO] {
        let normalized = Array(Set(symbols.map(Self.normalizedSymbol).filter { !$0.isEmpty }))
        guard !normalized.isEmpty else { return [:] }
        let response: GetQuotesResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Market.getQuotes,
            body: SymbolsRequestDTO(symbols: Array(normalized.prefix(100))),
            auth: .requiredAppSession
        )
        var bySymbol: [String: VicuStockQuoteDTO] = [:]
        for quote in response.quotes {
            bySymbol[Self.normalizedSymbol(quote.symbol)] = quote
        }
        return bySymbol
    }

    private func fetchCandlesticks(
        symbol: String,
        range: AssetChartRange,
        now: Date
    ) async throws -> [AlpacaMarketBar] {
        let (period, count, startDate): (String, Int, String?) = switch range {
        case .oneDay:
            ("CANDLESTICK_PERIOD_5M", 240, nil)
        case .oneWeek:
            ("CANDLESTICK_PERIOD_15M", 300, nil)
        case .oneMonth:
            ("CANDLESTICK_PERIOD_DAY", 35, nil)
        case .threeMonths:
            ("CANDLESTICK_PERIOD_DAY", 95, nil)
        case .oneYear:
            ("CANDLESTICK_PERIOD_WEEK", 56, nil)
        case .yearToDate:
            ("CANDLESTICK_PERIOD_DAY", 260, VicuProtoJSON.formatTimestamp(range.startDate(now: now)))
        }

        let response: GetCandlesticksResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Market.getCandlesticks,
            body: GetCandlesticksRequestDTO(
                symbol: symbol,
                period: period,
                adjustType: "ADJUST_TYPE_FORWARD",
                count: startDate == nil ? count : nil,
                startDate: startDate,
                endDate: startDate != nil ? VicuProtoJSON.formatTimestamp(now) : nil,
                tradeSession: range == .oneDay ? "CANDLESTICK_TRADE_SESSION_ALL" : "CANDLESTICK_TRADE_SESSION_REGULAR"
            ),
            auth: .requiredAppSession
        )

        return response.candlesticks.map { candle in
            AlpacaMarketBar(
                symbol: symbol,
                open: candle.open,
                high: candle.high,
                low: candle.low,
                close: candle.close,
                volume: candle.volume.map(Double.init),
                vwap: nil,
                tradeCount: nil,
                timestamp: candle.timestamp
            )
        }
    }

    private static func normalizedSymbol(_ symbol: String) -> String {
        symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private static func toIndexQuote(
        title: String,
        symbol: String,
        quote: VicuStockQuoteDTO?
    ) -> MarketIndexQuote {
        let price = quote?.resolvedDisplayPrice
        let prev = quote?.prevClose
        let change: Double? = if let price, let prev, prev > 0 {
            price - prev
        } else {
            nil
        }
        let pctFraction: Double? = if let price, let prev, prev > 0 {
            (price - prev) / prev
        } else if let pct = quote?.changePercent {
            pct / 100.0
        } else {
            nil
        }
        return MarketIndexQuote(
            id: symbol,
            title: title,
            symbol: symbol,
            price: price,
            change: change,
            percentChange: pctFraction
        )
    }

    private static func toMarketActiveSymbol(
        symbol: String,
        companyName: String?,
        quote: VicuStockQuoteDTO?
    ) -> MarketActiveSymbol {
        let price = quote?.resolvedDisplayPrice
        let prev = quote?.prevClose
        let change: Double? = if let price, let prev, prev > 0 {
            price - prev
        } else {
            nil
        }
        let pctFraction: Double? = if let price, let prev, prev > 0 {
            (price - prev) / prev
        } else if let pct = quote?.changePercent {
            pct / 100.0
        } else {
            nil
        }
        return MarketActiveSymbol(
            symbol: symbol,
            companyName: companyName,
            price: price,
            change: change,
            percentChange: pctFraction,
            volume: quote?.volume.map(Double.init),
            tradeCount: nil
        )
    }

    private static func makeOptionSnapshot(
        contractSymbol: String,
        quote: VicuOptionQuoteDTO?
    ) -> AlpacaOptionSnapshot {
        let trade: AlpacaOptionTrade? = if let price = quote?.lastDone, price > 0 {
            AlpacaOptionTrade(
                fromPrice: price,
                timestamp: quote?.timestamp
            )
        } else {
            nil
        }
        let iv = quote?.impliedVolatility.flatMap { Double($0) }
        return AlpacaOptionSnapshot(
            contractSymbol: contractSymbol,
            latestTrade: trade,
            latestQuote: nil,
            greeks: nil,
            impliedVolatility: iv
        )
    }

    /// Synthesizes authoritative US Eastern weekday trading sessions (`04:00` pre, `09:30–16:00` regular, `16:00–20:00` post)
    /// when operating without direct Alpaca `/v3/clock` credentials.
    static func synthesizedMarketSchedule(now: Date = Date()) -> (clock: AlpacaMarketClock, calendar: [AlpacaCalendarDay]) {
        var nyCalendar = Calendar(identifier: .gregorian)
        nyCalendar.timeZone = TimeZone(identifier: "America/New_York") ?? .current

        var days: [AlpacaCalendarDay] = []
        for offset in -2...10 {
            guard let date = nyCalendar.date(byAdding: .day, value: offset, to: now) else { continue }
            let weekday = nyCalendar.component(.weekday, from: date)
            guard weekday != 1 && weekday != 7 else { continue } // Mon..Fri

            let comps = nyCalendar.dateComponents([.year, .month, .day], from: date)
            guard let year = comps.year, let month = comps.month, let day = comps.day else { continue }
            let dateText = String(format: "%04d-%02d-%02d", year, month, day)

            func makeNYTimestamp(hour: Int, minute: Int) -> String? {
                nyCalendar.date(
                    from: DateComponents(
                        timeZone: nyCalendar.timeZone,
                        year: year,
                        month: month,
                        day: day,
                        hour: hour,
                        minute: minute,
                        second: 0
                    )
                ).map(VicuProtoJSON.formatTimestamp)
            }

            if let coreStart = makeNYTimestamp(hour: 9, minute: 30),
               let coreEnd = makeNYTimestamp(hour: 16, minute: 0) {
                days.append(
                    AlpacaCalendarDay(
                        date: dateText,
                        coreStart: coreStart,
                        coreEnd: coreEnd,
                        preStart: makeNYTimestamp(hour: 4, minute: 0),
                        preEnd: coreStart,
                        postStart: coreEnd,
                        postEnd: makeNYTimestamp(hour: 20, minute: 0),
                        settlementDate: nil
                    )
                )
            }
        }

        let intervals = MarketSessionSchedule.intervals(from: days)
        let active = MarketSessionSchedule.activeInterval(at: now, in: intervals)
        let phase: String = switch active?.session {
        case .regular: "open"
        case .preMarket: "pre_market"
        case .afterHours: "post_market"
        case .overnight: "overnight"
        case nil: "closed"
        }

        let nextOpen = days
            .compactMap { AlpacaDateParser.date($0.coreStart).map { ($0, $0) } }
            .first { $0.0 > now }
            .map { VicuProtoJSON.formatTimestamp($0.0) }
        let nextClose = days
            .compactMap { AlpacaDateParser.date($0.coreEnd).map { ($0, $0) } }
            .first { $0.0 > now }
            .map { VicuProtoJSON.formatTimestamp($0.0) }

        let weekday = nyCalendar.component(.weekday, from: now)
        let clock = AlpacaMarketClock(
            timestamp: VicuProtoJSON.formatTimestamp(now),
            isMarketDay: weekday != 1 && weekday != 7,
            isOpen: active?.session == .regular,
            nextOpen: nextOpen,
            nextClose: nextClose,
            phase: phase,
            phaseUntil: active.map { VicuProtoJSON.formatTimestamp($0.end) }
        )
        return (clock, days)
    }
}

private extension AlpacaOptionTrade {
    init(fromPrice price: Double, timestamp: String?) {
        var json: [String: Any] = ["p": price]
        if let timestamp, !timestamp.isEmpty {
            json["t"] = timestamp
        }
        let data = (try? JSONSerialization.data(withJSONObject: json)) ?? Data("{}".utf8)
        self = (try? JSONDecoder().decode(AlpacaOptionTrade.self, from: data)) ?? {
            try! JSONDecoder().decode(AlpacaOptionTrade.self, from: Data("{}".utf8))
        }()
    }
}

// MARK: - MarketService Connect-JSON DTOs

private struct SymbolsRequestDTO: Encodable, Sendable {
    let symbols: [String]
}

struct VicuSingleSymbolRequestDTO: Encodable, Sendable {
    let symbol: String
}

private struct GetCandlesticksRequestDTO: Encodable, Sendable {
    let symbol: String
    let period: String
    let adjustType: String
    let count: Int?
    let startDate: String?
    let endDate: String?
    let tradeSession: String
}

private struct GetOptionChainRequestDTO: Encodable, Sendable {
    let symbol: String
    let expiryDate: String
    let standardOnly: Bool
    let offset: Int
    let limit: Int
}

private struct GetQuotesResponseDTO: Decodable, Sendable {
    let quotes: [VicuStockQuoteDTO]

    enum CodingKeys: String, CodingKey { case quotes }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        quotes = try c.decodeIfPresent([VicuStockQuoteDTO].self, forKey: .quotes) ?? []
    }
}

struct VicuStockQuoteDTO: Decodable, Sendable {
    let symbol: String
    let lastDone: Double?
    let prevClose: Double?
    let open: Double?
    let high: Double?
    let low: Double?
    let volume: Int64?
    let timestamp: String?
    let changePercent: Double?
    let effectivePrice: Double?
    let effectiveTimestamp: String?

    enum CodingKeys: String, CodingKey {
        case symbol
        case lastDone
        case prevClose
        case open
        case high
        case low
        case volume
        case timestamp
        case changePercent
        case effectivePrice
        case effectiveTimestamp
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? ""
        lastDone = c.decodeProtoDoubleIfPresent(forKey: .lastDone)
        prevClose = c.decodeProtoDoubleIfPresent(forKey: .prevClose)
        open = c.decodeProtoDoubleIfPresent(forKey: .open)
        high = c.decodeProtoDoubleIfPresent(forKey: .high)
        low = c.decodeProtoDoubleIfPresent(forKey: .low)
        volume = c.decodeProtoInt64IfPresent(forKey: .volume)
        timestamp = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .timestamp))
        changePercent = c.decodeProtoDoubleIfPresent(forKey: .changePercent)
        effectivePrice = c.decodeProtoDoubleIfPresent(forKey: .effectivePrice)
        effectiveTimestamp = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .effectiveTimestamp))
    }

    var resolvedDisplayPrice: Double? {
        if let effectivePrice, effectivePrice > 0 {
            return effectivePrice
        }
        if let lastDone, lastDone > 0 {
            return lastDone
        }
        return prevClose
    }

    func toAlpacaStockSnapshot(latestQuote: AlpacaStockQuote? = nil) -> AlpacaStockSnapshot {
        let price = resolvedDisplayPrice
        let trade = price.map { value in
            AlpacaStockTrade(
                symbol: symbol,
                exchange: nil,
                price: value,
                size: nil,
                timestamp: effectiveTimestamp ?? timestamp,
                conditions: nil,
                tape: nil
            )
        }
        let dailyBar = AlpacaMarketBar(
            symbol: symbol,
            open: open,
            high: high,
            low: low,
            close: lastDone ?? price,
            volume: volume.map(Double.init),
            vwap: nil,
            tradeCount: nil,
            timestamp: timestamp
        )
        let previousBar = prevClose.map { close in
            AlpacaMarketBar(
                symbol: symbol,
                open: close,
                high: close,
                low: close,
                close: close,
                volume: nil,
                vwap: nil,
                tradeCount: nil,
                timestamp: nil
            )
        }
        return AlpacaStockSnapshot(
            latestTrade: trade,
            latestQuote: latestQuote,
            minuteBar: dailyBar,
            dailyBar: dailyBar,
            previousDailyBar: previousBar
        )
    }
}

private struct GetCandlesticksResponseDTO: Decodable, Sendable {
    struct CandleDTO: Decodable, Sendable {
        let open: Double?
        let high: Double?
        let low: Double?
        let close: Double?
        let volume: Int64?
        let timestamp: String?

        enum CodingKeys: String, CodingKey {
            case open, high, low, close, volume, timestamp
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            open = c.decodeProtoDoubleIfPresent(forKey: .open)
            high = c.decodeProtoDoubleIfPresent(forKey: .high)
            low = c.decodeProtoDoubleIfPresent(forKey: .low)
            close = c.decodeProtoDoubleIfPresent(forKey: .close)
            volume = c.decodeProtoInt64IfPresent(forKey: .volume)
            timestamp = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .timestamp))
        }
    }

    let candlesticks: [CandleDTO]

    enum CodingKeys: String, CodingKey { case candlesticks }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        candlesticks = try c.decodeIfPresent([CandleDTO].self, forKey: .candlesticks) ?? []
    }
}

private struct GetStaticInfoResponseDTO: Decodable, Sendable {
    struct InfoDTO: Decodable, Sendable {
        let symbol: String?
        let nameEn: String?
        let nameCn: String?
        let exchange: String?
    }

    let infos: [InfoDTO]
    enum CodingKeys: String, CodingKey { case infos }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        infos = try c.decodeIfPresent([InfoDTO].self, forKey: .infos) ?? []
    }
}

struct VicuDepthResponseDTO: Decodable, Sendable {
    struct LevelDTO: Decodable, Sendable {
        let position: Int32?
        let price: Double?
        let volume: Int64?

        enum CodingKeys: String, CodingKey { case position, price, volume }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            position = c.decodeProtoInt64IfPresent(forKey: .position).flatMap { Int32(exactly: $0) }
            price = c.decodeProtoDoubleIfPresent(forKey: .price)
            volume = c.decodeProtoInt64IfPresent(forKey: .volume)
        }
    }

    let asks: [LevelDTO]
    let bids: [LevelDTO]

    enum CodingKeys: String, CodingKey { case asks, bids }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        asks = try c.decodeIfPresent([LevelDTO].self, forKey: .asks) ?? []
        bids = try c.decodeIfPresent([LevelDTO].self, forKey: .bids) ?? []
    }

    func toBestStockQuote(symbol: String, timestamp: String) -> AlpacaStockQuote? {
        let bestAsk = asks
            .compactMap { level -> (price: Double, position: Int32, volume: Int64?)? in
                guard let price = level.price, price.isFinite, price > 0 else { return nil }
                return (price, level.position ?? .max, level.volume)
            }
            .min { lhs, rhs in
                if lhs.price != rhs.price {
                    return lhs.price < rhs.price
                }
                return lhs.position < rhs.position
            }

        let bestBid = bids
            .compactMap { level -> (price: Double, position: Int32, volume: Int64?)? in
                guard let price = level.price, price.isFinite, price > 0 else { return nil }
                return (price, level.position ?? .max, level.volume)
            }
            .max { lhs, rhs in
                if lhs.price != rhs.price {
                    return lhs.price < rhs.price
                }
                return lhs.position > rhs.position
            }

        guard bestAsk != nil || bestBid != nil else {
            return nil
        }

        return AlpacaStockQuote(
            symbol: symbol,
            askExchange: nil,
            askPrice: bestAsk?.price,
            askSize: bestAsk?.volume.flatMap { $0 > 0 ? Double($0) : nil },
            bidExchange: nil,
            bidPrice: bestBid?.price,
            bidSize: bestBid?.volume.flatMap { $0 > 0 ? Double($0) : nil },
            conditions: nil,
            timestamp: timestamp,
            tape: nil
        )
    }
}

private struct GetOptionChainExpiriesResponseDTO: Decodable, Sendable {
    let expiryDates: [String]
    enum CodingKeys: String, CodingKey { case expiryDates }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        expiryDates = try c.decodeIfPresent([String].self, forKey: .expiryDates) ?? []
    }
}

private struct GetOptionChainResponseDTO: Decodable, Sendable {
    struct ContractDTO: Decodable, Sendable {
        let symbol: String
        let occSymbol: String?
        let direction: String?
        let strikePrice: Double?

        enum CodingKeys: String, CodingKey {
            case symbol, occSymbol, direction, strikePrice
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? ""
            occSymbol = try c.decodeIfPresent(String.self, forKey: .occSymbol)
            direction = try c.decodeIfPresent(String.self, forKey: .direction)
            strikePrice = c.decodeProtoDoubleIfPresent(forKey: .strikePrice)
        }
    }

    let contracts: [ContractDTO]
    let nextOffset: Int

    enum CodingKeys: String, CodingKey { case contracts, nextOffset }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        contracts = try c.decodeIfPresent([ContractDTO].self, forKey: .contracts) ?? []
        nextOffset = try c.decodeIfPresent(Int.self, forKey: .nextOffset) ?? 0
    }
}

private struct GetOptionQuotesResponseDTO: Decodable, Sendable {
    let quotes: [VicuOptionQuoteDTO]
    enum CodingKeys: String, CodingKey { case quotes }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        quotes = try c.decodeIfPresent([VicuOptionQuoteDTO].self, forKey: .quotes) ?? []
    }
}

private struct VicuOptionQuoteDTO: Decodable, Sendable {
    let symbol: String
    let occSymbol: String?
    let lastDone: Double?
    let impliedVolatility: String?
    let timestamp: String?

    enum CodingKeys: String, CodingKey {
        case symbol, occSymbol, lastDone, impliedVolatility, timestamp
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? ""
        occSymbol = try c.decodeIfPresent(String.self, forKey: .occSymbol)
        lastDone = c.decodeProtoDoubleIfPresent(forKey: .lastDone)
        impliedVolatility = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .impliedVolatility))
        timestamp = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .timestamp))
    }
}

/// Runs `operation` and returns its value, or nil once `limit` has passed. The
/// operation is cancelled when the limit wins.
func firstResult<T: Sendable>(
    within limit: Duration,
    _ operation: @escaping @Sendable () async -> T?
) async -> T? {
    await withTaskGroup(of: T?.self) { group in
        group.addTask { await operation() }
        group.addTask {
            try? await Task.sleep(for: limit)
            return nil
        }
        let first = await group.next() ?? nil
        group.cancelAll()
        return first
    }
}
