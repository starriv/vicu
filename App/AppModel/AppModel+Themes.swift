import Foundation

extension AppModel {
    var canLoadInvestmentThemes: Bool {
        vicuSession != nil
    }

    func hydrateCachedThemesFromDisk() async {
        guard let activeContext = activeAccountContext, canLoadInvestmentThemes else {
            return
        }

        let themesKey = AppPageCacheKeys.marketThemes(context: activeContext)
        let pageCache = services.pageCache

        let cachedThemes: PageCacheLookup<[InvestmentTheme]>? = await withCheckedContinuation { continuation in
            marketCacheQueue.async {
                let value = pageCache.value([InvestmentTheme].self, for: themesKey, allowStale: true)
                continuation.resume(returning: value)
            }
        }

        guard isCurrentAccountContext(activeContext) else {
            return
        }

        if investmentThemes.isEmpty, let cachedThemes, !cachedThemes.value.isEmpty {
            investmentThemes = cachedThemes.value
            investmentThemesUpdatedAt = cachedThemes.cachedAt
            hasLoadedInvestmentThemes = true
        }
    }

    @discardableResult
    func fetchInvestmentThemes(forceRefresh: Bool = false) async throws -> [InvestmentTheme] {
        guard let activeContext = activeAccountContext, canLoadInvestmentThemes else {
            return []
        }

        if !forceRefresh,
           !investmentThemes.isEmpty,
           let updatedAt = investmentThemesUpdatedAt,
           Date().timeIntervalSince(updatedAt) < PageCachePolicy.marketThemes.freshTimeToLive {
            return investmentThemes
        }

        if let inFlight = inFlightThemesTask {
            return try await inFlight.value
        }

        if investmentThemes.isEmpty {
            isLoadingInvestmentThemes = true
        }
        investmentThemesError = nil

        let themeService = services.vicuTheme
        let task = Task<[InvestmentTheme], Error> {
            try await themeService.fetchThemes()
        }
        inFlightThemesTask = task

        defer {
            inFlightThemesTask = nil
            isLoadingInvestmentThemes = false
        }

        do {
            let fetched = try await task.value
            guard isCurrentAccountContext(activeContext) else {
                return fetched
            }

            investmentThemes = fetched
            investmentThemesUpdatedAt = Date()
            hasLoadedInvestmentThemes = true
            investmentThemesError = nil

            let cacheKey = AppPageCacheKeys.marketThemes(context: activeContext)
            let pageCache = services.pageCache
            marketCacheQueue.async {
                pageCache.setValue(fetched, for: cacheKey, policy: .marketThemes)
            }
            return fetched
        } catch where error.isRequestCancellation {
            throw error
        } catch {
            if isCurrentAccountContext(activeContext), investmentThemes.isEmpty {
                investmentThemesError = error.localizedDescription
            }
            throw error
        }
    }

    func hydrateCachedThemeDetailFromDisk(slug: String) async -> InvestmentThemeDetail? {
        guard let activeContext = activeAccountContext, canLoadInvestmentThemes else {
            return nil
        }

        let normalized = slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return nil }

        if let existing = themeDetailsBySlug[normalized] {
            return existing
        }

        let cacheKey = AppPageCacheKeys.marketThemeDetail(slug: normalized, context: activeContext)
        let pageCache = services.pageCache

        let lookup: PageCacheLookup<InvestmentThemeDetail>? = await withCheckedContinuation { continuation in
            marketCacheQueue.async {
                let value = pageCache.value(InvestmentThemeDetail.self, for: cacheKey, allowStale: true)
                continuation.resume(returning: value)
            }
        }

        guard isCurrentAccountContext(activeContext), let lookup else {
            return nil
        }

        themeDetailsBySlug[normalized] = lookup.value
        return lookup.value
    }

    @discardableResult
    func fetchInvestmentThemeDetail(slug: String, forceRefresh: Bool = false) async throws -> InvestmentThemeDetail {
        let normalized = slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let activeContext = activeAccountContext, canLoadInvestmentThemes, !normalized.isEmpty else {
            throw VicuServerError.unauthenticatedSession
        }

        if !forceRefresh,
           let cached = themeDetailsBySlug[normalized],
           let updatedAt = cached.theme.quote?.updatedAt ?? cached.theme.updatedAt,
           Date().timeIntervalSince(updatedAt) < PageCachePolicy.marketThemeDetail.freshTimeToLive {
            return cached
        }

        if let existingTask = inFlightThemeDetailTasks[normalized] {
            return try await existingTask.value
        }

        let themeService = services.vicuTheme
        let task = Task<InvestmentThemeDetail, Error> {
            try await themeService.fetchThemeDetail(slug: normalized)
        }
        inFlightThemeDetailTasks[normalized] = task

        defer {
            inFlightThemeDetailTasks.removeValue(forKey: normalized)
        }

        let detail = try await task.value
        guard isCurrentAccountContext(activeContext) else {
            return detail
        }

        themeDetailsBySlug[normalized] = detail

        // Also sync the matching summary entry in `investmentThemes` if present.
        if let index = investmentThemes.firstIndex(where: { $0.slug == normalized }) {
            let existing = investmentThemes[index]
            let memberSymbols = detail.members.map(\.symbol)
            investmentThemes[index] = InvestmentTheme(
                id: detail.theme.id,
                slug: detail.theme.slug,
                name: detail.theme.name,
                nameZh: detail.theme.nameZh,
                description: detail.theme.description,
                descriptionZh: detail.theme.descriptionZh,
                memberCount: detail.theme.memberCount,
                quote: detail.theme.quote ?? existing.quote,
                updatedAt: detail.theme.updatedAt ?? existing.updatedAt,
                previewSymbols: memberSymbols.isEmpty ? existing.previewSymbols : memberSymbols
            )
        }

        let cacheKey = AppPageCacheKeys.marketThemeDetail(slug: normalized, context: activeContext)
        let pageCache = services.pageCache
        marketCacheQueue.async {
            pageCache.setValue(detail, for: cacheKey, policy: .marketThemeDetail)
        }

        return detail
    }

    func updateLiveThemeQuote(slug: String, quote: ThemeQuoteSummary) {
        let normalized = slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let index = investmentThemes.firstIndex(where: { $0.slug == normalized }) else {
            return
        }
        let existing = investmentThemes[index]
        guard existing.quote != quote else {
            return
        }
        investmentThemes[index] = InvestmentTheme(
            id: existing.id,
            slug: existing.slug,
            name: existing.name,
            nameZh: existing.nameZh,
            description: existing.description,
            descriptionZh: existing.descriptionZh,
            memberCount: existing.memberCount,
            quote: quote,
            updatedAt: quote.updatedAt ?? existing.updatedAt,
            previewSymbols: existing.previewSymbols
        )
    }

    func resetInvestmentThemesState() {
        marketIntelGeneration += 1
        inFlightThemesTask?.cancel()
        inFlightThemesTask = nil
        inFlightMarketPulseTask?.cancel()
        inFlightMarketPulseTask = nil
        inFlightMarketTemperatureTask?.cancel()
        inFlightMarketTemperatureTask = nil
        for task in inFlightThemeDetailTasks.values {
            task.cancel()
        }
        inFlightThemeDetailTasks.removeAll()
        for task in inFlightStockInsightTasks.values {
            task.cancel()
        }
        inFlightStockInsightTasks.removeAll()
        investmentThemes = []
        investmentThemesUpdatedAt = nil
        isLoadingInvestmentThemes = false
        hasLoadedInvestmentThemes = false
        investmentThemesError = nil
        themeDetailsBySlug = [:]
        cloudMarketPulse = nil
        cloudMarketPulseUpdatedAt = nil
        cloudMarketTemperature = nil
        cloudMarketTemperatureUpdatedAt = nil
        cloudThemeBriefsBySlug = [:]
        stockInsightsBySymbol = [:]
        stockInsightOrder = []
        stockInsightFetchedAtBySymbol = [:]
        stockInsightRefreshingSymbols = []
    }

    /// How long a fetched pulse is reused before the server is asked again.
    /// The server rewrites it every ten minutes in session, so two minutes
    /// keeps a visible pulse close behind without a request on every poll.
    static let marketPulseReuseInterval: TimeInterval = 120

    static func nextMarketIntelPollDelay(since updatedAt: Date?, now: Date = Date()) -> TimeInterval {
        guard let updatedAt else { return marketPulseReuseInterval }
        let elapsed = max(0, now.timeIntervalSince(updatedAt))
        return max(1, marketPulseReuseInterval - elapsed)
    }

    func fetchCloudMarketPulse(forceRefresh: Bool = false) async {
        await fetchCoalescedMarketIntel(
            forceRefresh: forceRefresh,
            valueKeyPath: \.cloudMarketPulse,
            updatedAtKeyPath: \.cloudMarketPulseUpdatedAt,
            inFlightKeyPath: \.inFlightMarketPulseTask
        ) { service in
            try await service.fetchMarketPulse()
        }
    }

    /// Fetches the market temperature, which the server recomputes on the
    /// pulse's schedule, so it shares the pulse's reuse interval. The last
    /// reading is kept when the server has none or is offline.
    func fetchCloudMarketTemperature(forceRefresh: Bool = false) async {
        await fetchCoalescedMarketIntel(
            forceRefresh: forceRefresh,
            valueKeyPath: \.cloudMarketTemperature,
            updatedAtKeyPath: \.cloudMarketTemperatureUpdatedAt,
            inFlightKeyPath: \.inFlightMarketTemperatureTask
        ) { service in
            try await service.fetchMarketTemperature()
        }
    }

    private func fetchCoalescedMarketIntel<Value: Sendable>(
        forceRefresh: Bool,
        valueKeyPath: ReferenceWritableKeyPath<AppModel, Value?>,
        updatedAtKeyPath: ReferenceWritableKeyPath<AppModel, Date?>,
        inFlightKeyPath: ReferenceWritableKeyPath<AppModel, Task<Value?, Error>?>,
        fetch: @escaping @Sendable (VicuMarketIntelligenceServicing) async throws -> Value?
    ) async {
        guard canLoadInvestmentThemes else { return }
        if !forceRefresh,
           let updatedAt = self[keyPath: updatedAtKeyPath],
           Date().timeIntervalSince(updatedAt) < Self.marketPulseReuseInterval {
            return
        }
        if let inFlight = self[keyPath: inFlightKeyPath] {
            _ = try? await inFlight.value
            return
        }

        let generation = marketIntelGeneration
        let marketIntel = services.vicuMarketIntelligence
        let task = Task<Value?, Error> {
            try await fetch(marketIntel)
        }
        self[keyPath: inFlightKeyPath] = task
        defer {
            if marketIntelGeneration == generation {
                self[keyPath: inFlightKeyPath] = nil
            }
        }

        do {
            let fetched = try await task.value
            guard canLoadInvestmentThemes, marketIntelGeneration == generation else { return }
            if let fetched {
                self[keyPath: valueKeyPath] = fetched
            }
            self[keyPath: updatedAtKeyPath] = Date()
        } catch where error.isRequestCancellation {
            return
        } catch {
            if canLoadInvestmentThemes, marketIntelGeneration == generation {
                self[keyPath: updatedAtKeyPath] = Date()
            }
        }
    }

    /// Fetches the server's news-grounded brief and returns the latest one held
    /// for the slug (the cached one when the server has none yet or is offline).
    @discardableResult
    func fetchCloudThemeBrief(slug: String, forceRefresh: Bool = false) async -> CloudThemeBrief? {
        guard canLoadInvestmentThemes else { return nil }
        let normalized = slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return nil }
        if !forceRefresh, let cached = cloudThemeBriefsBySlug[normalized] {
            return cached
        }
        do {
            if let fetched = try await services.vicuMarketIntelligence.fetchThemeBrief(slug: normalized),
               !fetched.driverZh.isEmpty || !fetched.driverEn.isEmpty {
                if cloudThemeBriefsBySlug[normalized] != fetched {
                    cloudThemeBriefsBySlug[normalized] = fetched
                }
            }
        } catch {
            // Keep the last brief; the view falls back to the local price-only line.
        }
        return cloudThemeBriefsBySlug[normalized]
    }

    private static let stockInsightFreshTTL: TimeInterval = 30
    private static let stockInsightCacheLimit = 50

    func normalizedStockInsightSymbol(_ symbol: String) -> String {
        symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    func stockInsight(for symbol: String) -> CloudStockInsight? {
        let normalized = normalizedStockInsightSymbol(symbol)
        guard !normalized.isEmpty else { return nil }
        return stockInsightsBySymbol[normalized]
    }

    func isStockInsightRefreshing(for symbol: String) -> Bool {
        let normalized = normalizedStockInsightSymbol(symbol)
        guard !normalized.isEmpty else { return false }
        return stockInsightRefreshingSymbols.contains(normalized)
    }

    /// Asks the server for a stock's shared AI insight and keeps the latest
    /// one for the symbol. A failed request reports `.unavailable` but leaves
    /// the insight already held in place.
    @discardableResult
    func fetchStockInsight(symbol: String, forceRefresh: Bool = false) async -> StockInsightFetch {
        let normalized = normalizedStockInsightSymbol(symbol)
        do {
            return try await fetchStockInsightThrowing(symbol: normalized, forceRefresh: forceRefresh)
        } catch {
            return .unavailable
        }
    }

    /// Polls for an insight while the server is writing one. Does not surface
    /// pending state until the server confirms `.pending`, avoiding layout jump
    /// on symbols with no insight.
    func pollStockInsight(
        symbol: String,
        forceRefresh: Bool = false,
        onPendingChange: ((Bool) -> Void)? = nil
    ) async {
        let normalized = normalizedStockInsightSymbol(symbol)
        guard canLoadInvestmentThemes, !normalized.isEmpty else {
            onPendingChange?(false)
            return
        }
        defer { onPendingChange?(false) }

        var attempts = 0
        var consecutiveErrors = 0
        var hasActiveGeneration = false

        while !Task.isCancelled {
            do {
                let fetch = try await fetchStockInsightThrowing(
                    symbol: normalized,
                    forceRefresh: forceRefresh || attempts > 0
                )
                consecutiveErrors = 0
                switch fetch {
                case .pending:
                    hasActiveGeneration = true
                case .ready(_, refreshing: true):
                    hasActiveGeneration = true
                case .ready(_, refreshing: false), .unavailable:
                    break
                }
                onPendingChange?(fetch == .pending && stockInsightsBySymbol[normalized] == nil)
                guard StockInsightRefreshPolicy.shouldPoll(after: fetch, attempts: attempts) else {
                    break
                }
                attempts += 1
                try? await Task.sleep(for: .seconds(StockInsightRefreshPolicy.pollInterval))
            } catch where error.isRequestCancellation || Task.isCancelled {
                break
            } catch {
                if hasActiveGeneration,
                   consecutiveErrors < 2,
                   attempts < StockInsightRefreshPolicy.pollLimit {
                    consecutiveErrors += 1
                    attempts += 1
                    try? await Task.sleep(for: .seconds(StockInsightRefreshPolicy.pollInterval))
                } else {
                    break
                }
            }
        }
    }

    private func fetchStockInsightThrowing(
        symbol normalized: String,
        forceRefresh: Bool
    ) async throws -> StockInsightFetch {
        guard canLoadInvestmentThemes, !normalized.isEmpty else { return .unavailable }

        if !forceRefresh,
           let cached = stockInsightsBySymbol[normalized],
           !stockInsightRefreshingSymbols.contains(normalized),
           let fetchedAt = stockInsightFetchedAtBySymbol[normalized],
           Date().timeIntervalSince(fetchedAt) < Self.stockInsightFreshTTL {
            return .ready(cached, refreshing: false)
        }

        if let existingTask = inFlightStockInsightTasks[normalized] {
            return try await existingTask.value
        }

        let marketIntel = services.vicuMarketIntelligence
        let task = Task<StockInsightFetch, Error> {
            try await marketIntel.fetchStockInsight(symbol: normalized)
        }
        inFlightStockInsightTasks[normalized] = task
        defer {
            inFlightStockInsightTasks.removeValue(forKey: normalized)
        }

        let fetch = try await task.value
        guard canLoadInvestmentThemes else { return .unavailable }

        switch fetch {
        case let .ready(insight, refreshing):
            storeStockInsight(insight, for: normalized)
            stockInsightFetchedAtBySymbol[normalized] = Date()
            if refreshing {
                stockInsightRefreshingSymbols.insert(normalized)
            } else {
                stockInsightRefreshingSymbols.remove(normalized)
            }
        case .pending:
            stockInsightFetchedAtBySymbol.removeValue(forKey: normalized)
        case .unavailable:
            stockInsightRefreshingSymbols.remove(normalized)
        }
        return fetch
    }

    private func storeStockInsight(_ insight: CloudStockInsight, for normalizedSymbol: String) {
        if stockInsightsBySymbol[normalizedSymbol] != insight {
            stockInsightsBySymbol[normalizedSymbol] = insight
        }
        stockInsightOrder.removeAll { $0 == normalizedSymbol }
        stockInsightOrder.append(normalizedSymbol)
        while stockInsightOrder.count > Self.stockInsightCacheLimit {
            let evicted = stockInsightOrder.removeFirst()
            stockInsightsBySymbol.removeValue(forKey: evicted)
            stockInsightFetchedAtBySymbol.removeValue(forKey: evicted)
            stockInsightRefreshingSymbols.remove(evicted)
        }
    }
}
