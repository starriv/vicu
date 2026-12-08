import Foundation

// Page services wrap BrokerGateway + MarketsServicing into domain-focused protocols
// so each feature can be tested in isolation with a narrow mock, and so dual-mode
// routing (`directAlpaca` vs `vicuManaged`) remains invisible to UI views & stores.
struct AppServices: Sendable {
    let alpaca: any AlpacaServicing
    let broker: any BrokerGateway
    let vicuAuth: any VicuAuthServicing
    let vicuTrading: any VicuTradingServicing
    let vicuMarket: any VicuMarketServicing
    let vicuTheme: any VicuThemeServicing
    let vicuCompany: any VicuCompanyServicing
    let vicuMarketIntelligence: any VicuMarketIntelligenceServicing
    let vicuAssistant: any VicuAssistantServicing
    let vicuMarketStream: any VicuMarketStreaming
    let vicuSessionStore: any VicuSessionStoring
    let deviceKeyStore: any DeviceKeyStoring
    let sessionCoordinator: VicuSessionCoordinator
    let oauthCoordinator: any AlpacaOAuthCoordinating

    let home: any HomeServicing
    let intelligence: any PortfolioIntelligenceServicing
    let marketIntelligence: any MarketIntelligenceServicing
    let portfolio: any PortfolioServicing
    let orders: any OrdersServicing
    let markets: any MarketsServicing
    let watchlists: any WatchlistsServicing
    let trade: any TradeServicing
    let credentialConnection: any CredentialConnectionServicing
    let stockStream: any AlpacaStockStreaming
    let activityStream: any AlpacaActivityStreaming
    let tradeEventStream: any AlpacaTradeEventStreaming
    let appNotifier: any AppNotifying
    let credentialStore: any CredentialStore
    let configurationStore: any AppConfigurationStoring
    let pageCache: any PageCacheStoring

    init(
        alpaca: any AlpacaServicing,
        broker: (any BrokerGateway)? = nil,
        vicuAuth: (any VicuAuthServicing)? = nil,
        vicuTrading: (any VicuTradingServicing)? = nil,
        vicuMarket: (any VicuMarketServicing)? = nil,
        vicuTheme: (any VicuThemeServicing)? = nil,
        vicuCompany: (any VicuCompanyServicing)? = nil,
        vicuMarketIntelligence: (any VicuMarketIntelligenceServicing)? = nil,
        vicuAssistant: (any VicuAssistantServicing)? = nil,
        vicuMarketStream: any VicuMarketStreaming = NoopVicuMarketStreamClient(),
        vicuSessionStore: any VicuSessionStoring = InMemoryVicuSessionStore(),
        deviceKeyStore: any DeviceKeyStoring = InMemoryDeviceKeyStore(),
        signer: VicuRequestSigner? = nil,
        sessionCoordinator: VicuSessionCoordinator? = nil,
        oauthCoordinator: (any AlpacaOAuthCoordinating)? = nil,
        home: (any HomeServicing)? = nil,
        intelligence: (any PortfolioIntelligenceServicing)? = nil,
        marketIntelligence: (any MarketIntelligenceServicing)? = nil,
        portfolio: (any PortfolioServicing)? = nil,
        orders: (any OrdersServicing)? = nil,
        markets: (any MarketsServicing)? = nil,
        watchlists: (any WatchlistsServicing)? = nil,
        trade: (any TradeServicing)? = nil,
        credentialConnection: (any CredentialConnectionServicing)? = nil,
        stockStream: any AlpacaStockStreaming = AlpacaStockStreamClient.shared,
        activityStream: any AlpacaActivityStreaming = NoopAlpacaActivityStreamClient(),
        tradeEventStream: any AlpacaTradeEventStreaming = AlpacaTradeEventStreamClient.shared,
        appNotifier: any AppNotifying = AppNotificationCenter.shared,
        credentialStore: any CredentialStore,
        // Default evaluates at call site — opens SQLite and runs migration.
        // Tests should pass MemoryAppConfigurationStore() explicitly to avoid disk I/O.
        configurationStore: any AppConfigurationStoring = AppConfigurationStoreFactory.live(),
        pageCache: any PageCacheStoring = PageCacheStoreFactory.live()
    ) {
        // One signer (and therefore one `VicuSigningClock`) must be shared by Refresh, unary RPCs and the
        // quote WebSocket so a `CLOCK_SKEW` correction learned on any path applies to all of them.
        let resolvedSigner = signer ?? sessionCoordinator?.signer ?? VicuRequestSigner(keyStore: deviceKeyStore)
        let resolvedSessionCoordinator = sessionCoordinator ?? VicuSessionCoordinator(
            sessionStore: vicuSessionStore,
            signer: resolvedSigner
        )
        let connectTransport = VicuConnectTransport(
            signer: resolvedSigner,
            sessionCoordinator: resolvedSessionCoordinator
        )
        let resolvedVicuAuth = vicuAuth ?? VicuAuthClient(
            connect: connectTransport,
            keyStore: deviceKeyStore,
            sessionCoordinator: resolvedSessionCoordinator
        )
        let resolvedVicuTrading = vicuTrading ?? VicuTradingClient(
            connect: connectTransport,
            sessionCoordinator: resolvedSessionCoordinator
        )
        let resolvedVicuMarket = vicuMarket ?? VicuMarketClient(connect: connectTransport)
        let resolvedVicuTheme = vicuTheme ?? VicuThemeClient(connect: connectTransport)
        let resolvedVicuMarketIntelligence = vicuMarketIntelligence ?? VicuMarketIntelligenceClient(connect: connectTransport)
        let resolvedBroker = broker ?? RoutingBrokerGateway(
            alpaca: alpaca,
            vicuTrading: resolvedVicuTrading
        )
        let resolvedMarkets = markets ?? MarketsService(
            alpaca: alpaca,
            vicuMarket: resolvedVicuMarket,
            broker: resolvedBroker
        )

        self.alpaca = alpaca
        self.broker = resolvedBroker
        self.vicuAuth = resolvedVicuAuth
        self.vicuTrading = resolvedVicuTrading
        self.vicuMarket = resolvedVicuMarket
        self.vicuTheme = resolvedVicuTheme
        self.vicuCompany = vicuCompany ?? VicuCompanyClient(connect: connectTransport)
        self.vicuMarketIntelligence = resolvedVicuMarketIntelligence
        self.vicuAssistant = vicuAssistant ?? VicuAssistantClient(connect: connectTransport)
        self.vicuMarketStream = vicuMarketStream
        self.vicuSessionStore = vicuSessionStore
        self.deviceKeyStore = deviceKeyStore
        self.sessionCoordinator = resolvedSessionCoordinator
        self.oauthCoordinator = oauthCoordinator ?? MainActor.assumeIsolated { NoopAlpacaOAuthCoordinator() }

        self.home = home ?? HomeService(broker: resolvedBroker)
        self.intelligence = intelligence ?? LocalPortfolioIntelligenceService()
        self.marketIntelligence = marketIntelligence ?? LocalMarketIntelligenceService()
        self.portfolio = portfolio ?? PortfolioService(broker: resolvedBroker)
        self.orders = orders ?? OrdersService(broker: resolvedBroker)
        self.markets = resolvedMarkets
        self.watchlists = watchlists ?? WatchlistsService(
            alpaca: alpaca,
            markets: resolvedMarkets,
            vicuTrading: resolvedVicuTrading,
            configurationStore: configurationStore
        )
        self.trade = trade ?? TradeService(
            broker: resolvedBroker,
            markets: resolvedMarkets
        )
        self.credentialConnection = credentialConnection ?? CredentialConnectionService(alpaca: alpaca)
        self.stockStream = stockStream
        self.activityStream = activityStream
        self.tradeEventStream = tradeEventStream
        self.appNotifier = appNotifier
        self.credentialStore = credentialStore
        self.configurationStore = configurationStore
        self.pageCache = pageCache
    }

    @MainActor
    static var live: AppServices {
        let alpaca = AlpacaClient()
        let sessionStore = KeychainVicuSessionStore()
        let deviceKeyStore = KeychainDeviceKeyStore()
        let signer = VicuRequestSigner(keyStore: deviceKeyStore)
        let sessionCoordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer
        )
        let connectTransport = VicuConnectTransport(
            signer: signer,
            sessionCoordinator: sessionCoordinator
        )
        return AppServices(
            alpaca: alpaca,
            vicuMarketStream: VicuMarketStreamClient(connect: connectTransport),
            vicuSessionStore: sessionStore,
            deviceKeyStore: deviceKeyStore,
            signer: signer,
            sessionCoordinator: sessionCoordinator,
            oauthCoordinator: AlpacaOAuthCoordinator(),
            credentialStore: KeychainCredentialStore()
        )
    }
}
