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
        inFlightThemesTask?.cancel()
        inFlightThemesTask = nil
        for task in inFlightThemeDetailTasks.values {
            task.cancel()
        }
        inFlightThemeDetailTasks.removeAll()
        investmentThemes = []
        investmentThemesUpdatedAt = nil
        isLoadingInvestmentThemes = false
        hasLoadedInvestmentThemes = false
        investmentThemesError = nil
        themeDetailsBySlug = [:]
        cloudMarketPulse = nil
        cloudMarketPulseUpdatedAt = nil
        cloudThemeBriefsBySlug = [:]
    }

    func fetchCloudMarketPulse(forceRefresh: Bool = false) async {
        guard canLoadInvestmentThemes else { return }
        if !forceRefresh,
           let updatedAt = cloudMarketPulseUpdatedAt,
           Date().timeIntervalSince(updatedAt) < 120 {
            return
        }
        do {
            let fetched = try await services.vicuMarketIntelligence.fetchMarketPulse()
            if let fetched {
                cloudMarketPulse = fetched
                cloudMarketPulseUpdatedAt = Date()
            }
        } catch {
            // Silently fall back to L1 local intelligence when L2 is not yet populated or offline.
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
}
