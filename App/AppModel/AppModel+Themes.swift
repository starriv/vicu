import Foundation
import RxSwift

extension AppModel {

    // MARK: - Theme state
    //
    // Theme summaries are held once, in `themeQuotes`, each with the server version it was computed at.
    // ListThemes, GetTheme and the market WebSocket topics all read one versioned snapshot on the
    // server, so every write keeps whichever is newer and a late response never rolls a value back.
    // The catalog (`themeCatalog`) and loaded details (`themeDetailRecords`) hold no summary; the
    // views below compose them with the store.

    /// Published themes in display order, each with its current summary.
    var investmentThemes: [InvestmentTheme] {
        themeCatalog.map { $0.withQuote(themeQuotes[$0.slug].flatMap(\.quote)) }
    }

    /// Loaded theme details by slug, each with its current summary.
    var themeDetailsBySlug: [String: InvestmentThemeDetail] {
        themeDetailRecords.mapValues(composedDetail)
    }

    func themeDetail(for slug: String) -> InvestmentThemeDetail? {
        themeDetailRecords[normalizedThemeSlug(slug)].map(composedDetail)
    }

    /// Returns the server summary currently held for `slug` (including `nil` when the server
    /// explicitly cleared it), falling back to `fallback` only when no entry is held yet.
    func resolvedThemeQuote(for slug: String, fallback: ThemeQuoteSummary?) -> ThemeQuoteSummary? {
        let normalized = normalizedThemeSlug(slug)
        if let held = themeQuotes[normalized] {
            return held.quote
        }
        return fallback
    }

    /// The server summary for a theme, wherever it came from.
    func themeQuote(for slug: String) -> ThemeQuoteSummary? {
        resolvedThemeQuote(for: slug, fallback: nil)
    }

    /// True while the market WebSocket delivers `themes` frames; polling `ListThemes` is then unnecessary.
    var isThemeQuotesLive: Bool {
        liveTopics.contains(ThemeQuotesFrame.topicName)
    }

    private func composedDetail(_ record: ThemeDetailRecord) -> InvestmentThemeDetail {
        InvestmentThemeDetail(
            theme: record.theme.withQuote(themeQuotes[record.theme.slug].flatMap(\.quote)),
            members: record.members,
            quotesVersion: record.version
        )
    }

    private func normalizedThemeSlug(_ slug: String) -> String {
        slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Writes summaries computed at `version`, skipping any theme that already holds a newer one.
    /// Version 0 (a cache, or a server that sends none) never replaces a versioned summary.
    func storeThemeQuotes(_ quotes: [(slug: String, quote: ThemeQuoteSummary?)], version: Int64) {
        var next = themeQuotes
        for entry in quotes {
            if let held = next[entry.slug], held.version > version { continue }
            next[entry.slug] = VersionedThemeQuote(version: version, quote: entry.quote)
        }
        if next != themeQuotes {
            themeQuotes = next
        }
    }

    /// How often the live catalog is revalidated while WebSocket frames keep quotes current,
    /// so end-of-day `heat` updates still arrive even when the catalog display order did not change.
    static let liveThemeCatalogRefreshInterval: TimeInterval = 15 * 60

    func shouldRefreshLiveThemeCatalog(now: Date = Date()) -> Bool {
        guard let updatedAt = investmentThemesUpdatedAt else { return true }
        return now.timeIntervalSince(updatedAt) >= Self.liveThemeCatalogRefreshInterval
    }

    private func storeThemeCatalog(_ themes: [InvestmentTheme], fromDiskCache: Bool = false) {
        let catalog = themes.map { $0.withQuote(nil) }
        if catalog != themeCatalog {
            themeCatalog = catalog
        }
        guard !fromDiskCache else { return }
        for entry in catalog {
            if var record = themeDetailRecords[entry.slug], record.theme != entry {
                record.theme = entry
                themeDetailRecords[entry.slug] = record
            }
        }
    }

    /// Stores a fetched or cached detail: its summary through the store, its members unless newer ones are held.
    private func storeThemeDetail(_ detail: InvestmentThemeDetail, fromDiskCache: Bool = false) {
        let slug = detail.theme.slug
        let incomingTheme = detail.theme.withQuote(nil)

        if fromDiskCache {
            storeThemeQuotes([(slug, detail.theme.quote)], version: 0)
            guard themeDetailRecords[slug] == nil else { return }
            let resolvedTheme = themeCatalog.first(where: { $0.slug == slug }) ?? incomingTheme
            themeDetailRecords[slug] = ThemeDetailRecord(theme: resolvedTheme, members: detail.members, version: 0)
            return
        }

        let version = detail.quotesVersion ?? 0
        storeThemeQuotes([(slug, detail.theme.quote)], version: version)
        if let index = themeCatalog.firstIndex(where: { $0.slug == slug }), themeCatalog[index] != incomingTheme {
            themeCatalog[index] = incomingTheme
        }
        if var held = themeDetailRecords[slug], held.version > version {
            if held.theme != incomingTheme {
                held.theme = incomingTheme
                themeDetailRecords[slug] = held
            }
            return
        }
        let record = ThemeDetailRecord(theme: incomingTheme, members: detail.members, version: version)
        if themeDetailRecords[slug] != record {
            themeDetailRecords[slug] = record
        }
    }

    func hydrateCachedThemesFromDisk() async {
        guard let activeContext = activeAccountContext else {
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

        if themeCatalog.isEmpty, let cachedThemes, !cachedThemes.value.isEmpty {
            storeThemeCatalog(cachedThemes.value, fromDiskCache: true)
            storeThemeQuotes(cachedThemes.value.map { ($0.slug, $0.quote) }, version: 0)
            investmentThemesUpdatedAt = cachedThemes.cachedAt
            hasLoadedInvestmentThemes = true
        }
    }

    @discardableResult
    func fetchInvestmentThemes(forceRefresh: Bool = false) async throws -> [InvestmentTheme] {
        guard let activeContext = activeAccountContext else {
            return []
        }

        if !forceRefresh,
           !themeCatalog.isEmpty,
           let updatedAt = investmentThemesUpdatedAt,
           Date().timeIntervalSince(updatedAt) < PageCachePolicy.marketThemes.freshTimeToLive {
            return investmentThemes
        }

        if let inFlight = inFlightThemesTask {
            _ = try await inFlight.value
            return investmentThemes
        }

        if themeCatalog.isEmpty {
            isLoadingInvestmentThemes = true
        }
        investmentThemesError = nil

        let generation = marketIntelGeneration
        let themeService = services.vicuTheme
        let task = Task<InvestmentThemeList, Error> {
            try await themeService.fetchThemes()
        }
        inFlightThemesTask = task

        defer {
            if marketIntelGeneration == generation {
                inFlightThemesTask = nil
                isLoadingInvestmentThemes = false
            }
        }

        do {
            let fetched = try await task.value
            guard isCurrentAccountContext(activeContext), marketIntelGeneration == generation else {
                return fetched.themes
            }

            storeThemeCatalog(fetched.themes)
            storeThemeQuotes(fetched.themes.map { ($0.slug, $0.quote) }, version: fetched.quotesVersion)
            investmentThemesUpdatedAt = Date()
            hasLoadedInvestmentThemes = true
            investmentThemesError = nil

            let themes = investmentThemes
            let cacheKey = AppPageCacheKeys.marketThemes(context: activeContext)
            let pageCache = services.pageCache
            marketCacheQueue.async {
                pageCache.setValue(themes, for: cacheKey, policy: .marketThemes)
            }
            return themes
        } catch where error.isRequestCancellation {
            throw error
        } catch {
            if isCurrentAccountContext(activeContext), themeCatalog.isEmpty {
                investmentThemesError = error.localizedDescription
            }
            throw error
        }
    }

    func hydrateCachedThemeDetailFromDisk(slug: String) async -> InvestmentThemeDetail? {
        guard let activeContext = activeAccountContext else {
            return nil
        }

        let normalized = normalizedThemeSlug(slug)
        guard !normalized.isEmpty else { return nil }

        if let existing = themeDetail(for: normalized) {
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

        storeThemeDetail(lookup.value, fromDiskCache: true)
        return themeDetail(for: normalized)
    }

    @discardableResult
    func fetchInvestmentThemeDetail(slug: String, forceRefresh: Bool = false) async throws -> InvestmentThemeDetail {
        let normalized = normalizedThemeSlug(slug)
        guard let activeContext = activeAccountContext, !normalized.isEmpty else {
            throw VicuServerError.unauthenticatedSession
        }

        if !forceRefresh,
           let cached = themeDetail(for: normalized),
           let fetchedAt = themeDetailFetchedAtBySlug[normalized],
           Date().timeIntervalSince(fetchedAt) < PageCachePolicy.marketThemeDetail.freshTimeToLive {
            return cached
        }

        if let existingTask = inFlightThemeDetailTasks[normalized] {
            let fetched = try await existingTask.value
            return themeDetail(for: normalized) ?? fetched
        }

        let themeService = services.vicuTheme
        let task = Task<InvestmentThemeDetail, Error> {
            try await themeService.fetchThemeDetail(slug: normalized)
        }
        inFlightThemeDetailTasks[normalized] = task

        defer {
            inFlightThemeDetailTasks.removeValue(forKey: normalized)
        }

        let fetched = try await task.value
        guard isCurrentAccountContext(activeContext) else {
            return fetched
        }

        storeThemeDetail(fetched)
        themeDetailFetchedAtBySlug[normalized] = Date()
        themeDetailRefreshRequestedFor[normalized] = nil
        let detail = themeDetail(for: normalized) ?? fetched

        let cacheKey = AppPageCacheKeys.marketThemeDetail(slug: normalized, context: activeContext)
        let pageCache = services.pageCache
        marketCacheQueue.async {
            pageCache.setValue(detail, for: cacheKey, policy: .marketThemeDetail)
        }

        return detail
    }

    /// Forgets a theme the server no longer publishes.
    func dropThemeDetail(slug: String) {
        let normalized = normalizedThemeSlug(slug)
        themeDetailRecords[normalized] = nil
        themeDetailFetchedAtBySlug[normalized] = nil
        themeDetailRefreshRequestedFor[normalized] = nil
    }

    // MARK: - Topic frames

    /// Applies one `themes` frame: the summaries it lists.
    func applyThemeQuotesFrame(_ frame: ThemeQuotesFrame) {
        storeThemeQuotes(frame.themes.map { ($0.slug, $0.quote) }, version: frame.version)

        // A full frame lists the whole catalog in display order. When it differs from the catalog held,
        // themes were added, removed or reordered: fetch the catalog once for that order.
        if frame.full, hasLoadedInvestmentThemes {
            let framed = frame.themes.map(\.slug)
            if framed == themeCatalog.map(\.slug) {
                themeCatalogRefreshRequestedFor = nil
            } else if framed != themeCatalogRefreshRequestedFor {
                themeCatalogRefreshRequestedFor = framed
                Task { [weak self] in
                    guard let self else { return }
                    do {
                        _ = try await self.fetchInvestmentThemes(forceRefresh: true)
                    } catch {
                        if self.themeCatalogRefreshRequestedFor == framed {
                            self.themeCatalogRefreshRequestedFor = nil
                        }
                    }
                }
            }
        }
    }

    /// Applies one `theme:<slug>` frame: the summary, and the member quotes of a loaded detail.
    func applyThemeDetailFrame(_ frame: ThemeDetailFrame) {
        let slug = frame.slug
        guard !frame.removed else {
            storeThemeQuotes([(slug, nil)], version: frame.version)
            dropThemeDetail(slug: slug)
            return
        }
        storeThemeQuotes([(slug, frame.quote)], version: frame.version)

        guard var record = themeDetailRecords[slug], frame.version >= record.version else { return }
        var quotes: [String: ThemeMemberQuote?] = [:]
        for member in frame.members {
            quotes[member.symbol] = .some(member.quote)
        }
        record.members = record.members.map { member in
            guard let quote = quotes[member.symbol] else { return member }
            return member.withQuote(quote)
        }
        record.version = frame.version
        if themeDetailRecords[slug] != record {
            themeDetailRecords[slug] = record
        }

        // A full frame lists every member in display order. When it differs from the detail held,
        // the theme was edited: fetch it once for that member list.
        if frame.full {
            let framed = frame.members.map(\.symbol)
            if framed == record.members.map(\.symbol) {
                themeDetailRefreshRequestedFor[slug] = nil
            } else if framed != themeDetailRefreshRequestedFor[slug] {
                themeDetailRefreshRequestedFor[slug] = framed
                Task { [weak self] in
                    guard let self else { return }
                    do {
                        _ = try await self.fetchInvestmentThemeDetail(slug: slug, forceRefresh: true)
                    } catch {
                        if self.themeDetailRefreshRequestedFor[slug] == framed {
                            self.themeDetailRefreshRequestedFor[slug] = nil
                        }
                    }
                }
            }
        }
    }

    // MARK: - Following topics

    /// How often a theme view asks the server while its topic is not delivering frames.
    static let themePollInterval: Duration = .seconds(20)

    /// Follows the `themes` topic until the calling task is cancelled.
    func followThemeQuotes() async {
        await followTopic(.themeList)
    }

    /// Follows one theme's topic until the calling task is cancelled, fetching the theme while
    /// the topic is not delivering frames (no session, or the socket is down).
    func followThemeDetail(slug: String) async {
        let normalized = normalizedThemeSlug(slug)
        guard !normalized.isEmpty else { return }
        let topic = MarketTopic.themeDetail(slug: normalized)
        async let follow: Void = followTopic(topic)
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: Self.themePollInterval)
            } catch {
                break
            }
            if !liveTopics.contains(topic.name) {
                _ = try? await fetchInvestmentThemeDetail(slug: normalized, forceRefresh: true)
            }
        }
        await follow
    }

    /// Keeps one shared subscription per topic while any caller follows it; frames are applied
    /// to the theme state and `liveTopics` says which topics are delivering.
    private func followTopic(_ topic: MarketTopic) async {
        guard !Task.isCancelled else { return }
        let name = topic.name
        let follow: TopicFollow
        if let existing = topicFollows[name] {
            follow = existing
        } else {
            follow = TopicFollow(topic: topic)
            topicFollows[name] = follow
        }
        follow.count += 1
        if follow.subscription == nil, activeAccountContext != nil {
            startTopicSubscription(follow)
        }
        defer {
            follow.count -= 1
            if follow.count == 0 {
                follow.subscription?.dispose()
                follow.subscription = nil
                if topicFollows[name] === follow {
                    topicFollows[name] = nil
                }
                liveTopics.remove(name)
            }
        }
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: .seconds(3_600))
            } catch {
                break
            }
        }
    }

    private func startTopicSubscription(_ follow: TopicFollow) {
        let topic = follow.topic
        follow.subscription?.dispose()
        follow.subscription = services.vicuMarketStream.topic(topic.name)
            .observe(on: MainScheduler.instance)
            .subscribe(onNext: { [weak self] event in
                MainActor.assumeIsolated {
                    self?.handleTopicEvent(event, topic: topic)
                }
            })
    }

    func stopAllTopicSubscriptions() {
        for follow in topicFollows.values {
            follow.subscription?.dispose()
            follow.subscription = nil
        }
        liveTopics.removeAll()
    }

    func restartActiveTopicSubscriptionsIfNeeded() {
        guard !topicFollows.isEmpty else { return }
        stopAllTopicSubscriptions()
        guard activeAccountContext != nil else { return }
        for follow in topicFollows.values where follow.count > 0 {
            startTopicSubscription(follow)
        }
    }

    private func handleTopicEvent(_ event: VicuMarketTopicEvent, topic: MarketTopic) {
        switch event {
        case .frame(let data):
            switch topic {
            case .themeList:
                guard let frame = try? ThemeQuotesFrameDTO.decode(data) else { return }
                applyThemeQuotesFrame(frame)
            case .themeDetail:
                guard let frame = try? ThemeDetailFrameDTO.decode(data) else { return }
                applyThemeDetailFrame(frame)
            }
            if !liveTopics.contains(topic.name) {
                liveTopics.insert(topic.name)
            }
        case .connection(let status):
            // Live only once frames arrive; any other state hands updates back to polling.
            if status != .live, liveTopics.contains(topic.name) {
                liveTopics.remove(topic.name)
            }
        }
    }

    func resetInvestmentThemesState() {
        marketIntelGeneration += 1
        stopAllTopicSubscriptions()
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
        themeCatalog = []
        themeQuotes = [:]
        investmentThemesUpdatedAt = nil
        isLoadingInvestmentThemes = false
        hasLoadedInvestmentThemes = false
        investmentThemesError = nil
        themeDetailRecords = [:]
        themeDetailFetchedAtBySlug = [:]
        themeCatalogRefreshRequestedFor = nil
        themeDetailRefreshRequestedFor = [:]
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
            guard marketIntelGeneration == generation else { return }
            if let fetched {
                self[keyPath: valueKeyPath] = fetched
            }
            self[keyPath: updatedAtKeyPath] = Date()
        } catch where error.isRequestCancellation {
            return
        } catch {
            if marketIntelGeneration == generation {
                self[keyPath: updatedAtKeyPath] = Date()
            }
        }
    }

    /// Fetches the server's news-grounded brief and returns the latest one held
    /// for the slug (the cached one when the server has none yet or is offline).
    @discardableResult
    func fetchCloudThemeBrief(slug: String, forceRefresh: Bool = false) async -> CloudThemeBrief? {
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
        guard !normalized.isEmpty else {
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
        guard !normalized.isEmpty else { return .unavailable }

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

/// A server topic the app follows on the market WebSocket.
enum MarketTopic: Hashable, Sendable {
    case themeList
    case themeDetail(slug: String)

    var name: String {
        switch self {
        case .themeList: ThemeQuotesFrame.topicName
        case .themeDetail(let slug): ThemeDetailFrame.topicName(slug: slug)
        }
    }
}

/// One shared topic subscription and how many callers follow it.
@MainActor
final class TopicFollow {
    let topic: MarketTopic
    var count = 0
    var subscription: Disposable?

    init(topic: MarketTopic) {
        self.topic = topic
    }
}
