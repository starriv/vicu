import Foundation

extension AppModel {
    func fetchWatchlists() async throws -> [AlpacaWatchlist] {
        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.apiKeyRequired(locale: appLanguage.locale))
        }

        let summaries = try await services.watchlists.fetchWatchlists(context: activeContext)
        guard !summaries.isEmpty else {
            return []
        }

        if activeContext.isVicuManaged {
            return summaries
        }

        let watchlists = services.watchlists
        return try await withThrowingTaskGroup(of: (Int, AlpacaWatchlist).self) { group in
            for (index, summary) in summaries.enumerated() {
                group.addTask {
                    let detail = try await watchlists.fetchWatchlist(id: summary.id, context: activeContext)
                    return (index, detail)
                }
            }

            var detailedWatchlists = Array<AlpacaWatchlist?>(repeating: nil, count: summaries.count)
            for try await (index, watchlist) in group {
                detailedWatchlists[index] = watchlist
            }

            return detailedWatchlists.compactMap(\.self)
        }
    }

    func createWatchlist(name: String, symbols: [String]) async throws -> AlpacaWatchlist {
        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.apiKeyRequired(locale: appLanguage.locale))
        }

        let resolvedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !resolvedName.isEmpty else {
            throw APIClientError.underlying(L10n.Watchlists.nameRequired(locale: appLanguage.locale))
        }

        let watchlist = try await services.watchlists.createWatchlist(
            name: resolvedName,
            symbols: symbols,
            context: activeContext
        )
        synchronizeFavoritesWatchlistAfterUpsert(watchlist, context: activeContext)
        return watchlist
    }

    func updateWatchlist(id: String, name: String, symbols: [String], previousName: String? = nil) async throws -> AlpacaWatchlist {
        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.apiKeyRequired(locale: appLanguage.locale))
        }

        let resolvedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !resolvedName.isEmpty else {
            throw APIClientError.underlying(L10n.Watchlists.nameRequired(locale: appLanguage.locale))
        }

        let watchlist = try await services.watchlists.updateWatchlist(
            id: id,
            name: resolvedName,
            symbols: symbols,
            context: activeContext
        )
        if previousName?.caseInsensitiveCompare(Self.favoritesWatchlistName) == .orderedSame,
           watchlist.name.caseInsensitiveCompare(Self.favoritesWatchlistName) != .orderedSame {
            invalidateFavoritesWatchlist(context: activeContext)
        } else {
            synchronizeFavoritesWatchlistAfterUpsert(watchlist, context: activeContext)
        }
        return watchlist
    }

    func deleteWatchlist(_ watchlist: AlpacaWatchlist) async throws {
        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.apiKeyRequired(locale: appLanguage.locale))
        }

        try await services.watchlists.deleteWatchlist(id: watchlist.id, context: activeContext)
        if isFavoritesWatchlist(watchlist) {
            invalidateFavoritesWatchlist(context: activeContext)
        }
    }

    func addSymbol(_ symbol: String, to watchlist: AlpacaWatchlist) async throws -> AlpacaWatchlist {
        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.apiKeyRequired(locale: appLanguage.locale))
        }

        let normalizedSymbol = Self.normalizedWatchlistSymbol(symbol)
        guard !normalizedSymbol.isEmpty else {
            throw APIClientError.underlying(L10n.Watchlists.invalidSymbol(locale: appLanguage.locale))
        }

        let updatedWatchlist = try await services.watchlists.addSymbol(
            normalizedSymbol,
            toWatchlist: watchlist.id,
            context: activeContext
        )
        synchronizeFavoritesWatchlistAfterUpsert(updatedWatchlist, context: activeContext)
        return updatedWatchlist
    }

    func removeSymbol(_ symbol: String, from watchlist: AlpacaWatchlist) async throws -> AlpacaWatchlist {
        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.apiKeyRequired(locale: appLanguage.locale))
        }

        let normalizedSymbol = Self.normalizedWatchlistSymbol(symbol)
        guard !normalizedSymbol.isEmpty else {
            throw APIClientError.underlying(L10n.Watchlists.invalidSymbol(locale: appLanguage.locale))
        }

        let updatedWatchlist = try await services.watchlists.removeSymbol(
            normalizedSymbol,
            fromWatchlist: watchlist.id,
            context: activeContext
        )
        synchronizeFavoritesWatchlistAfterUpsert(updatedWatchlist, context: activeContext)
        return updatedWatchlist
    }

    func searchWatchlistAssets(query: String, limit: Int = 16) async throws -> [AlpacaAsset] {
        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.apiKeyRequired(locale: appLanguage.locale))
        }

        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedQuery.isEmpty else {
            return []
        }

        let assets = try await watchlistAssets(context: activeContext)
        return await Task.detached(priority: .userInitiated) {
            Self.rankMarketAssets(assets, query: normalizedQuery, limit: limit)
        }.value
    }

    private func synchronizeFavoritesWatchlistAfterUpsert(_ watchlist: AlpacaWatchlist, context: ActiveAccountContext) {
        guard isCurrentAccountContext(context) else { return }
        let wasFavorites = favoritesWatchlist?.id == watchlist.id
        let isFavoritesName = watchlist.name.caseInsensitiveCompare(Self.favoritesWatchlistName) == .orderedSame
        guard wasFavorites || isFavoritesName else {
            return
        }

        guard isFavoritesName else {
            invalidateFavoritesWatchlist(context: context)
            return
        }

        inFlightFavoriteSymbolsTask?.cancel()
        inFlightFavoriteSymbolsTask = nil
        favoriteCacheRevision += 1
        hasLoadedFavoriteMarketSymbols = true
        favoriteMarketSymbolsUpdatedAt = Date()
        favoritesWatchlist = watchlist
        isLoadingFavoriteMarketSymbols = false
        favoriteMarketSymbolsError = nil
        updateFavoriteMarketSymbols(from: watchlist)
        persistFavoriteMarketSymbolsCache(context: context)
    }

    private func isFavoritesWatchlist(_ watchlist: AlpacaWatchlist) -> Bool {
        favoritesWatchlist?.id == watchlist.id
            || watchlist.name.caseInsensitiveCompare(Self.favoritesWatchlistName) == .orderedSame
    }

    private func watchlistAssets(context: ActiveAccountContext) async throws -> [AlpacaAsset] {
        if let cached = assetCache.watchlistAssets,
           let cacheDate = assetCache.watchlistAssetsDate,
           Date().timeIntervalSince(cacheDate) < assetCache.watchlistAssetsTTL {
            return cached
        }

        let fetchedAssets = try await services.watchlists.fetchAssets(assetClass: nil, context: context)
        let assets = fetchedAssets.filter { asset in
            !asset.symbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && asset.status?.lowercased() == "active"
        }

        assetCache.watchlistAssets = assets
        assetCache.watchlistAssetsDate = Date()
        return assets
    }

    private static func normalizedWatchlistSymbol(_ symbol: String) -> String {
        symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }
}
