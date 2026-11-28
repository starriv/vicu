import Foundation

extension AppModel {
    func refresh() async {
        guard let activeCredentials = credentials else {
            credentialsStatus = .missing
            connectionDiagnostics = nil
            portfolio.clear()
            stopAccountEventListeners()
            return
        }

        let portfolioService = services.portfolio
        let ordersService = services.orders
        let historyRange = portfolio.historyRange
        let accountCreatedAt = portfolio.account?.createdAt
        let displayLocale = appLanguage.locale
        var didReceiveValue = false
        var firstFailure: PortfolioRefreshFailure?
        var authenticationFailure: PortfolioRefreshFailure?

        portfolio.prepareForRefresh()
        defer {
            portfolio.isRefreshing = false
            if portfolioHistoryTask == nil {
                portfolio.isLoadingHistory = false
            }
        }

        await withTaskGroup(of: PortfolioRefreshResult.self) { group in
            group.addTask {
                do {
                    return .account(try await portfolioService.fetchAccount(credentials: activeCredentials))
                } catch {
                    return .failure(.init(segment: .account, error: error))
                }
            }

            group.addTask {
                do {
                    return .positions(try await portfolioService.fetchPositions(credentials: activeCredentials))
                } catch {
                    return .failure(.init(segment: .positions, error: error))
                }
            }

            group.addTask {
                do {
                    return .orders(try await ordersService.fetchRecentOrders(credentials: activeCredentials))
                } catch {
                    return .failure(.init(segment: .orders, error: error))
                }
            }

            group.addTask {
                do {
                    return .history(
                        range: historyRange,
                        try await portfolioService.fetchPortfolioHistory(
                            range: historyRange,
                            accountCreatedAt: accountCreatedAt,
                            credentials: activeCredentials
                        )
                    )
                } catch {
                    return .failure(.init(
                        segment: .history,
                        error: error,
                        displayMessage: APIErrorDisplayMessage.message(for: error, locale: displayLocale)
                    ))
                }
            }

            for await result in group {
                guard isCurrentCredentialContext(activeCredentials) else {
                    group.cancelAll()
                    return
                }

                switch result {
                case .account(let account):
                    portfolio.applyAccount(account)
                    credentialsStatus = .connected(activeCredentials.environment)
                    startAccountEventListeners(credentials: activeCredentials)
                    lastError = nil
                    didReceiveValue = true
                case .positions(let positions):
                    portfolio.applyPositions(positions)
                    didReceiveValue = true
                case .orders(let orders):
                    portfolio.applyOrders(orders)
                    didReceiveValue = true
                case .history(let range, let history):
                    portfolio.applyHistory(history, for: range)
                    didReceiveValue = true
                case .failure(let failure):
                    guard !failure.isCancellation else {
                        continue
                    }

                    if failure.segment == .history, let displayMessage = failure.displayMessage {
                        portfolio.markHistoryFailed(
                            historyRange,
                            message: displayMessage,
                            isServerError: failure.isServerError
                        )
                    }
                    firstFailure = firstFailure ?? failure
                    if failure.isAuthenticationFailure {
                        authenticationFailure = failure
                    }
                }
            }
        }

        guard isCurrentCredentialContext(activeCredentials) else {
            return
        }

        if let authenticationFailure {
            applyPortfolioRefreshFailure(authenticationFailure, credentials: activeCredentials)
        } else if didReceiveValue {
            credentialsStatus = .connected(activeCredentials.environment)
            lastError = nil
            await refreshFavoriteMarketSymbols()
        } else if let firstFailure {
            applyPortfolioRefreshFailure(firstFailure, credentials: activeCredentials)
        }

        await liveActivities.start()
        await liveActivities.portfolioDidRefresh()
    }

    func refreshPositions() async throws {
        guard let activeCredentials = credentials else {
            credentialsStatus = .missing
            connectionDiagnostics = nil
            portfolio.clear()
            throw APIClientError.underlying(L10n.Credentials.apiKeyRequired(locale: appLanguage.locale))
        }

        portfolio.isRefreshing = true
        defer { portfolio.isRefreshing = false }

        do {
            async let accountRequest = services.portfolio.fetchAccount(credentials: activeCredentials)
            async let positionsRequest = services.portfolio.fetchPositions(credentials: activeCredentials)
            let (account, positions) = try await (accountRequest, positionsRequest)
            guard isCurrentCredentialContext(activeCredentials) else {
                return
            }

            portfolio.applyAccount(account)
            portfolio.applyPositions(positions)
            credentialsStatus = .connected(activeCredentials.environment)
            lastError = nil
        } catch where error.isRequestCancellation {
            throw error
        } catch {
            guard isCurrentCredentialContext(activeCredentials) else {
                return
            }

            if error.isAuthenticationFailure {
                credentialsStatus = .failed(activeCredentials.environment, message: error.localizedDescription)
            } else if !credentialsStatus.isConnected {
                credentialsStatus = .connected(activeCredentials.environment)
            }
            lastError = error.localizedDescription
            throw error
        }
    }

    func selectPortfolioHistoryRange(_ range: PortfolioHistoryRange) async {
        guard portfolio.historyRange != range else {
            return
        }

        portfolioHistoryTask?.cancel()
        portfolioHistoryTask = nil
        portfolio.selectHistoryRange(range)

        if portfolio.isHistoryFresh(for: range) {
            portfolio.isLoadingHistory = false
            return
        }

        await refreshPortfolioHistory(for: range, forceRefresh: false)
    }

    /// - Parameter isUserInitiated: when true, a server error toasts even if this range already failed.
    func refreshPortfolioHistory(
        for targetRange: PortfolioHistoryRange? = nil,
        forceRefresh: Bool = true,
        isUserInitiated: Bool = false
    ) async {
        let requestedRange = targetRange ?? portfolio.historyRange
        guard let activeCredentials = credentials else {
            portfolio.history = []
            portfolio.historyLoadedRange = nil
            portfolio.hasLoadedHistory = false
            portfolio.isLoadingHistory = false
            return
        }

        if !forceRefresh, portfolio.isHistoryFresh(for: requestedRange) {
            if portfolio.historyRange == requestedRange {
                portfolio.selectHistoryRange(requestedRange)
                portfolio.isLoadingHistory = false
            }
            return
        }

        portfolioHistoryTask?.cancel()

        let hasCachedSeriesForRange = portfolio.historyByRange[requestedRange] != nil
        if portfolio.historyRange == requestedRange {
            portfolio.isLoadingHistory = !hasCachedSeriesForRange
        }

        let accountCreatedAt = portfolio.account?.createdAt
        let portfolioService = services.portfolio

        let task = Task { @MainActor [weak self] in
            guard let self else { return }

            do {
                let history = try await portfolioService.fetchPortfolioHistory(
                    range: requestedRange,
                    accountCreatedAt: accountCreatedAt,
                    credentials: activeCredentials
                )
                guard !Task.isCancelled,
                      self.isCurrentCredentialContext(activeCredentials) else {
                    return
                }

                self.portfolio.applyHistory(history, for: requestedRange)
                if self.portfolio.historyRange == requestedRange {
                    self.portfolio.isLoadingHistory = false
                }
                self.lastError = nil
            } catch where error.isRequestCancellation {
                return
            } catch {
                guard !Task.isCancelled,
                      self.isCurrentCredentialContext(activeCredentials) else {
                    return
                }

                self.portfolio.markHistoryFailed(
                    requestedRange,
                    message: APIErrorDisplayMessage.message(for: error, locale: self.appLanguage.locale),
                    isServerError: error.isServerError,
                    forceNotice: isUserInitiated
                )
                if self.portfolio.historyRange == requestedRange {
                    if !hasCachedSeriesForRange {
                        self.portfolio.history = []
                        self.portfolio.historyLoadedRange = requestedRange
                    }
                    self.portfolio.isLoadingHistory = false
                }
                self.lastError = error.localizedDescription
            }
        }

        portfolioHistoryTask = task
        await task.value
        if portfolioHistoryTask == task {
            portfolioHistoryTask = nil
        }
    }

    func analyzePortfolioIntelligence() async -> PortfolioIntelligenceSnapshot {
        await services.intelligence.analyze(
            portfolio: portfolio,
            environment: environment,
            locale: appLanguage.locale
        )
    }

    func askPortfolioCopilot(
        _ query: String,
        snapshot: PortfolioIntelligenceSnapshot
    ) async -> PortfolioCopilotMessage {
        await services.intelligence.respond(
            to: query,
            portfolio: portfolio,
            snapshot: snapshot,
            environment: environment,
            locale: appLanguage.locale
        )
    }

    func fetchAccountDetails() async throws -> AlpacaAccount {
        guard let credentials else {
            throw APIClientError.underlying(L10n.Credentials.apiKeyRequired(locale: appLanguage.locale))
        }

        let account = try await services.home.fetchAccount(credentials: credentials)
        portfolio.applyAccount(account)
        return account
    }

    func fetchAccountActivities(pageSize: Int = 100, pageToken: String? = nil) async throws -> AlpacaAccountActivitiesPage {
        guard let credentials else {
            throw APIClientError.underlying(L10n.Credentials.apiKeyRequired(locale: appLanguage.locale))
        }

        return try await services.home.fetchAccountActivities(
            pageSize: pageSize,
            pageToken: pageToken,
            credentials: credentials
        )
    }

    func fetchOrderDetail(orderID: String) async throws -> AlpacaOrder {
        guard let credentials else {
            throw APIClientError.underlying(L10n.Credentials.apiKeyRequired(locale: appLanguage.locale))
        }

        let order = try await services.orders.fetchOrder(id: orderID, nested: true, credentials: credentials)
        mergePortfolioOrder(order)
        return order
    }

    func cachedSymbolOrders(for symbol: String, after: Date? = nil) -> [AlpacaOrder]? {
        let normalizedSymbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalizedSymbol.isEmpty else { return nil }
        let afterDayKey = after.map { String(Int($0.timeIntervalSince1970 / 86_400)) } ?? "all"
        let cacheKey = "\(normalizedSymbol)|\(afterDayKey)"
        guard let cached = symbolOrdersCache[cacheKey],
              Date().timeIntervalSince(cached.cachedAt) < symbolOrdersCacheTTL else {
            return nil
        }
        return mergedWithPortfolioOrders(cached.value, symbol: normalizedSymbol)
    }

    func cachedSymbolOrders(symbol: String) -> [AlpacaOrder] {
        let normalizedSymbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalizedSymbol.isEmpty else {
            return []
        }
        let prefix = "\(normalizedSymbol)|"
        var newestEntry: TimedCacheEntry<[AlpacaOrder]>?
        for (key, entry) in symbolOrdersCache where key == normalizedSymbol || key.hasPrefix(prefix) {
            if let current = newestEntry {
                if entry.cachedAt > current.cachedAt {
                    newestEntry = entry
                }
            } else {
                newestEntry = entry
            }
        }
        let cached = newestEntry?.value ?? []
        return mergedWithPortfolioOrders(cached, symbol: normalizedSymbol)
    }

    func fetchSymbolOrders(
        symbol: String,
        after: Date? = nil,
        forceRefresh: Bool = false
    ) async throws -> [AlpacaOrder] {
        guard let activeCredentials = credentials else {
            throw APIClientError.underlying(L10n.Credentials.apiKeyRequired(locale: appLanguage.locale))
        }

        let normalizedSymbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalizedSymbol.isEmpty else {
            return []
        }

        // Key by the requested window too, so callers with different `after` dates
        // don't get each other's results. Rounded to the day to keep the key stable.
        let afterDayKey = after.map { String(Int($0.timeIntervalSince1970 / 86_400)) } ?? "all"
        let cacheKey = "\(normalizedSymbol)|\(afterDayKey)"
        let now = Date()
        if !forceRefresh,
           let cached = symbolOrdersCache[cacheKey],
           now.timeIntervalSince(cached.cachedAt) < symbolOrdersCacheTTL {
            return mergedWithPortfolioOrders(cached.value, symbol: normalizedSymbol)
        }

        let fetched = try await services.orders.fetchSymbolOrders(
            symbol: normalizedSymbol,
            after: after,
            limit: AppModel.symbolOrdersFetchLimit,
            credentials: activeCredentials
        )
        guard isCurrentCredentialContext(activeCredentials) else {
            return []
        }

        symbolOrdersCache[cacheKey] = TimedCacheEntry(value: fetched, cachedAt: Date())
        return mergedWithPortfolioOrders(fetched, symbol: normalizedSymbol)
    }

    private func mergedWithPortfolioOrders(_ fetched: [AlpacaOrder], symbol normalizedSymbol: String) -> [AlpacaOrder] {
        var ordersByID: [String: AlpacaOrder] = [:]
        ordersByID.reserveCapacity(fetched.count + 8)
        for order in fetched {
            ordersByID[order.id] = order
        }
        for order in portfolio.orders where order.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == normalizedSymbol {
            ordersByID[order.id] = order
        }
        return Array(ordersByID.values)
    }

    func cancelOrder(_ order: AlpacaOrder) async throws {
        guard order.supportsCancellation else {
            throw APIClientError.underlying(L10n.Orders.actionNotCancelable(locale: appLanguage.locale))
        }

        guard let credentials else {
            throw APIClientError.underlying(L10n.Credentials.apiKeyRequired(locale: appLanguage.locale))
        }

        try await services.orders.cancelOrder(id: order.id, credentials: credentials)
        lastError = nil
        await refresh()
    }

    @discardableResult
    func closePosition(_ position: AlpacaPosition) async throws -> AlpacaOrder {
        let symbolOrAssetID = closePositionIdentifier(for: position)
        guard !symbolOrAssetID.isEmpty else {
            throw APIClientError.underlying(L10n.PositionDetail.closeUnavailable(locale: appLanguage.locale))
        }

        guard let credentials else {
            throw APIClientError.underlying(L10n.Credentials.apiKeyRequired(locale: appLanguage.locale))
        }

        let order = try await services.portfolio.closeOpenPosition(
            symbolOrAssetID: symbolOrAssetID,
            credentials: credentials
        )
        mergePortfolioOrder(order)
        await liveActivities.orderDidChange(order)
        lastError = nil

        Task { @MainActor [weak self] in
            await self?.refresh()
        }

        return order
    }

    @discardableResult
    func replaceOrderPrice(_ order: AlpacaOrder, field: AlpacaOrderPriceField, priceText: String) async throws -> AlpacaOrder {
        guard order.supportsPriceReplacement else {
            throw APIClientError.underlying(L10n.Orders.actionNotReplaceable(locale: appLanguage.locale))
        }

        let price = try normalizedOrderPrice(priceText)
        let request = AlpacaReplaceOrderRequest.priceUpdate(price, field: field)
        let replacedOrder: AlpacaOrder

        if let credentials {
            replacedOrder = try await services.orders.replaceOrder(id: order.id, request: request, credentials: credentials)
        } else {
            throw APIClientError.underlying(L10n.Credentials.apiKeyRequired(locale: appLanguage.locale))
        }

        replacePortfolioOrder(oldID: order.id, with: replacedOrder)
        await liveActivities.orderDidChange(replacedOrder)
        lastError = nil
        return replacedOrder
    }

    func submit(_ draft: OrderDraft, clientOrderID: String?, confirmedEnvironment: TradeEnvironment) async -> TradeSubmitResult {
        guard let credentials else {
            let message = L10n.Trade.addCredentialsBeforeOrder(locale: appLanguage.locale)
            lastError = message
            return .failure(message)
        }

        guard environment == confirmedEnvironment, credentials.environment == confirmedEnvironment else {
            let message = L10n.string("trade.confirm.environment_changed", locale: appLanguage.locale)
            lastError = message
            return .failure(message)
        }

        do {
            let submittedOrder = try await services.trade.submitOrder(
                draft,
                clientOrderID: clientOrderID,
                credentials: credentials
            )
            guard isCurrentCredentialContext(credentials) else { return .success(submittedOrder) }
            mergePortfolioOrder(submittedOrder)
            await liveActivities.orderDidChange(submittedOrder)
            let appNotifier = services.appNotifier
            let notificationLocale = appLanguage.locale
            let notificationPreferencesSnapshot = notificationPreferences
            Task {
                await appNotifier.notify(
                    orderSubmitted: submittedOrder,
                    locale: notificationLocale,
                    preferences: notificationPreferencesSnapshot
                )
            }
            Task { @MainActor [weak self] in
                await self?.refresh()
            }
            lastError = nil
            return .success(submittedOrder)
        } catch {
            let message = localizedErrorDescription(error, locale: appLanguage.locale)
            lastError = message
            return .failure(message)
        }
    }

    private func localizedErrorDescription(_ error: Error, locale: Locale) -> String {
        if let orderError = error as? OrderDraftError {
            return orderError.errorDescription(locale: locale)
        }

        return error.localizedDescription
    }

    private func mergePortfolioOrder(_ order: AlpacaOrder) {
        if let index = portfolio.orders.firstIndex(where: { $0.id == order.id }) {
            portfolio.orders[index] = order
        } else {
            portfolio.orders.insert(order, at: 0)
        }
        let normalizedSymbol = order.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !normalizedSymbol.isEmpty {
            symbolOrdersCache.removeValue(forKey: normalizedSymbol)
        }
        portfolio.hasLoadedOrders = true
    }

    private func replacePortfolioOrder(oldID: String, with order: AlpacaOrder) {
        if oldID != order.id {
            removePortfolioOrder(id: oldID)
        }
        mergePortfolioOrder(order)
    }

    private func closePositionIdentifier(for position: AlpacaPosition) -> String {
        let normalizedSymbol = position.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !normalizedSymbol.isEmpty {
            return normalizedSymbol
        }

        return position.assetID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private func removePortfolioOrder(id: String) {
        portfolio.orders.removeAll { $0.id == id }
        portfolio.hasLoadedOrders = true
    }

    private func normalizedOrderPrice(_ text: String) throws -> String {
        let trimmed = NumberText.trimTrailingZeros(text)
        guard let decimal = NumberParser.decimal(from: trimmed), decimal > 0 else {
            throw APIClientError.underlying(L10n.Orders.invalidPrice(locale: appLanguage.locale))
        }
        return trimmed
    }

    func clearPortfolioSnapshot() {
        portfolioHistoryTask?.cancel()
        portfolioHistoryTask = nil
        symbolOrdersCache = [:]
        portfolio.clear()
    }

    private func applyPortfolioRefreshFailure(
        _ failure: PortfolioRefreshFailure,
        credentials: AlpacaCredentials
    ) {
        if failure.isAuthenticationFailure {
            credentialsStatus = .failed(credentials.environment, message: failure.message)
            stopAccountEventListeners()
        } else if !credentialsStatus.isConnected {
            credentialsStatus = .connected(credentials.environment)
        }

        lastError = failure.message
    }
}

private enum PortfolioRefreshSegment: Sendable {
    case account
    case positions
    case orders
    case history
}

private struct PortfolioRefreshFailure: Sendable {
    let segment: PortfolioRefreshSegment
    let message: String
    let isAuthenticationFailure: Bool
    let isCancellation: Bool
    /// User-facing message, set only for segments that surface their own error state (history).
    let displayMessage: String?
    let isServerError: Bool

    init(segment: PortfolioRefreshSegment, error: Error, displayMessage: String? = nil) {
        self.segment = segment
        self.displayMessage = displayMessage
        isServerError = error.isServerError
        message = error.localizedDescription
        isAuthenticationFailure = error.isAuthenticationFailure
        isCancellation = error.isRequestCancellation
    }
}

private enum PortfolioRefreshResult: Sendable {
    case account(AlpacaAccount)
    case positions([AlpacaPosition])
    case orders([AlpacaOrder])
    case history(range: PortfolioHistoryRange, [PortfolioHistoryPoint])
    case failure(PortfolioRefreshFailure)
}

private extension Error {
    /// HTTP 5xx from the API: the request was valid but the server failed to serve it.
    var isServerError: Bool {
        guard let statusCode = (self as? APIClientError)?.statusCode else {
            return false
        }
        return (500...599).contains(statusCode)
    }
}
