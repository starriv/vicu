import Foundation
import Observation
import RxSwift

@MainActor
@Observable
final class AppModel: AssetDetailServicing {
    var selectedTab: AppTab = .home
    var pendingOrdersListRequest: OrdersListRequest?
    var pendingOrderDetailRequest: OrderDetailNavigationRequest?
    var environment: TradeEnvironment = .live {
        didSet {
            services.configurationStore.setValue(environment, for: AppConfigurationKeys.App.tradeEnvironment)
        }
    }
    var hasCredentials = false
    var isCredentialBootstrapComplete = false
    var credentialsStatus: CredentialsStatus = .missing
    var connectionDiagnostics: ConnectionDiagnostics?
    var vicuSession: VicuSession?
    var activeAccountContext: ActiveAccountContext?
    var expiredOAuthIdentity: VicuLinkedIdentity?
    var oauthReconnectPrompt: OAuthReconnectPrompt?
    var brokerConnectPrompt: BrokerConnectPrompt?
    var paperAccountConnectedPrompt: PaperAccountConnectedPrompt?
    @ObservationIgnored var pendingPaperAccountPrompt: PaperAccountConnectedPrompt?
    @ObservationIgnored var lastServerBrokerPromptDismissedAt: Date?
    @ObservationIgnored var isRenewingGuestSession = false
    @ObservationIgnored var lastGuestRenewalAttemptAt: Date?
    var isStartingGuestSession = false
    var isOAuthAuthorizing = false

    var appearanceMode: AppearanceMode = .system {
        didSet {
            services.configurationStore.setValue(appearanceMode, for: AppConfigurationKeys.App.appearanceMode)
        }
    }
    var appLanguage: AppLanguage = .system {
        didSet {
            services.configurationStore.setValue(appLanguage, for: AppConfigurationKeys.App.appLanguage)
        }
    }
    var notificationPreferences: AppNotificationPreferences = .default {
        didSet {
            notificationPreferences.save(to: services.configurationStore)
        }
    }
    var liveActivitySettings: LiveActivitySettings = .default {
        didSet {
            liveActivitySettings.save(to: services.configurationStore)
            Task { @MainActor [weak self] in
                await self?.liveActivities.settingsDidChange()
            }
        }
    }
    var pendingCancellationOrderID: String?
    var logoDevAPIKey: String = "" {
        didSet {
            services.configurationStore.setValue(logoDevAPIKey, for: AppConfigurationKeys.Integrations.logoDevAPIKey)
        }
    }
    var isLogoDevEnabled = false {
        didSet {
            services.configurationStore.setValue(
                isLogoDevEnabled,
                for: AppConfigurationKeys.Integrations.isLogoDevEnabled
            )
        }
    }
    var showsChartTradeMarkers = true {
        didSet {
            services.configurationStore.setValue(
                showsChartTradeMarkers,
                for: AppConfigurationKeys.Chart.showsTradeMarkers
            )
        }
    }
    var allowsFractionalShares = true {
        didSet {
            services.configurationStore.setValue(
                allowsFractionalShares,
                for: AppConfigurationKeys.Trading.allowsFractionalShares
            )
        }
    }
    var brokerPrecisions: [BrokerProvider: BrokerPrecision] = BrokerPrecision.defaultMap
    var favoriteMarketSymbols: [String] = []
    var favoriteMarketAssetBySymbol: [String: AlpacaAsset] = [:]
    var favoriteMarketQuotesBySymbol: [String: MarketActiveSymbol] = [:]
    var cachedMarketOverview: MarketOverview?
    var isMarketOverviewFromStaleCache = false
    var themeCatalog: [InvestmentTheme] = []
    var themeQuotes: [String: VersionedThemeQuote] = [:]
    var investmentThemesUpdatedAt: Date?
    var isLoadingInvestmentThemes = false
    var hasLoadedInvestmentThemes = false
    var investmentThemesError: String?
    var themeDetailRecords: [String: ThemeDetailRecord] = [:]
    var cloudMarketPulse: CloudMarketPulse?
    var cloudMarketPulseUpdatedAt: Date?
    var cloudMarketTemperature: CloudMarketTemperature?
    var cloudMarketTemperatureUpdatedAt: Date?
    var cloudThemeBriefsBySlug: [String: CloudThemeBrief] = [:]
    var stockInsightsBySymbol: [String: CloudStockInsight] = [:]
    @ObservationIgnored var stockInsightOrder: [String] = []
    @ObservationIgnored var stockInsightFetchedAtBySymbol: [String: Date] = [:]
    @ObservationIgnored var stockInsightRefreshingSymbols: Set<String> = []
    var pageCacheScopeID: String?
    var isLoadingFavoriteMarketSymbols = false
    var hasLoadedFavoriteMarketSymbols = false
    var favoriteMarketSymbolsError: String?
    var portfolio = PortfolioState()
    let watchlistsStore = WatchlistsStore()
    let accountStore = AccountStore()
    var lastError: String?
    var credentialMessage: String?

    @ObservationIgnored static let favoritesWatchlistName = "favorites"
    @ObservationIgnored let services: AppServices
    @ObservationIgnored let brokerRuntime: BrokerRuntime
    @ObservationIgnored var favoritesWatchlist: AlpacaWatchlist?
    @ObservationIgnored let marketCacheQueue = DispatchQueue(label: "vicu.market-page-cache", qos: .utility)
    @ObservationIgnored var favoriteCacheRevision = 0
    var cachedMarketOverviewAt: Date?
    @ObservationIgnored var favoriteMarketSymbolsUpdatedAt: Date?
    @ObservationIgnored var inFlightMarketOverviewTask: Task<MarketOverview, Error>?
    @ObservationIgnored var inFlightThemesTask: Task<InvestmentThemeList, Error>?
    var liveTopics: Set<String> = []
    @ObservationIgnored var topicFollows: [String: TopicFollow] = [:]
    @ObservationIgnored var lastTopicFollowSessionUserID: String?
    @ObservationIgnored var themeCatalogRefreshRequestedFor: [String]?
    @ObservationIgnored var themeDetailRefreshRequestedFor: [String: [String]] = [:]
    @ObservationIgnored var themeDetailFetchedAtBySlug: [String: Date] = [:]
    @ObservationIgnored var inFlightThemeDetailTasks: [String: Task<InvestmentThemeDetail, Error>] = [:]
    @ObservationIgnored var inFlightStockInsightTasks: [String: Task<StockInsightFetch, Error>] = [:]
    @ObservationIgnored var inFlightMarketPulseTask: Task<CloudMarketPulse?, Error>?
    @ObservationIgnored var inFlightMarketTemperatureTask: Task<CloudMarketTemperature?, Error>?
    @ObservationIgnored var marketIntelGeneration = 0
    @ObservationIgnored var inFlightFavoriteSymbolsTask: Task<Void, Never>?
    @ObservationIgnored var inFlightFavoritesWatchlistTask: Task<AlpacaWatchlist, Error>?
    @ObservationIgnored var favoriteMutationGeneration = 0
    @ObservationIgnored var portfolioHistoryTask: Task<Void, Never>?
    @ObservationIgnored let assetCache = MarketAssetCache()
    @ObservationIgnored let searchCache = SearchDataCache()
    @ObservationIgnored let newsCache = NewsDataCache()
    @ObservationIgnored let optionCache = OptionDataCache()
    @ObservationIgnored var symbolOrdersCache: [String: TimedCacheEntry<[AlpacaOrder]>] = [:]
    @ObservationIgnored let symbolOrdersCacheTTL: TimeInterval = 60
    static let symbolOrdersFetchLimit = 500
    @ObservationIgnored var resolvedCompanyNameCache: [String: String] = [:]
    @ObservationIgnored var credentialOperationGeneration = 0
    @ObservationIgnored lazy var liveActivities: LiveActivityCoordinator = LiveActivityCoordinator(app: self)

    init(services: AppServices = .live) {
        self.services = services
        self.brokerRuntime = BrokerRuntime(catalog: services.brokers, core: services.brokerCore)
        let configurationStore = services.configurationStore
        self.environment = configurationStore.value(for: AppConfigurationKeys.App.tradeEnvironment)
        self.appearanceMode = configurationStore.value(for: AppConfigurationKeys.App.appearanceMode)
        self.appLanguage = configurationStore.value(for: AppConfigurationKeys.App.appLanguage)
        self.logoDevAPIKey = configurationStore.value(for: AppConfigurationKeys.Integrations.logoDevAPIKey)
        self.isLogoDevEnabled = configurationStore.value(for: AppConfigurationKeys.Integrations.isLogoDevEnabled)
        self.showsChartTradeMarkers = configurationStore.value(for: AppConfigurationKeys.Chart.showsTradeMarkers)
        self.allowsFractionalShares = configurationStore.value(for: AppConfigurationKeys.Trading.allowsFractionalShares)
        self.brokerPrecisions = Self.loadBrokerPrecisions(from: configurationStore)
        self.notificationPreferences = AppNotificationPreferences.load(from: configurationStore)
        self.liveActivitySettings = LiveActivitySettings.load(from: configurationStore)
        self.vicuSession = try? services.vicuSessionStore.load()
        let initialResolution = AccountContextResolver.resolve(
            environment: self.environment,
            session: self.vicuSession
        )
        AppPrecision.update(
            activeProvider: initialResolution.context?.brokerProvider,
            precisions: self.brokerPrecisions,
            ownerID: ObjectIdentifier(self)
        )
        self.brokerRuntime.setPrecision(
            self.brokerPrecisions[initialResolution.context?.brokerProvider ?? .alpaca]
                ?? BrokerPrecision.defaultPrecision(for: initialResolution.context?.brokerProvider)
        )

        if let notificationCenter = services.appNotifier as? AppNotificationCenter {
            notificationCenter.setResponseHandler { [weak self] route in
                self?.handleNotificationRoute(route)
            }
        }

        let coordinator = services.sessionCoordinator
        Task { [weak self] in
            await coordinator.setSessionInvalidationHandler { [weak self] in
                Task { @MainActor [weak self] in
                    await self?.handleServerSessionInvalidated()
                }
            }
            await coordinator.setOAuthReconnectHandler { [weak self] env, identityID in
                Task { @MainActor [weak self] in
                    self?.handleServerOAuthReconnectRequired(environment: env, identityID: identityID)
                }
            }
        }
    }

    var canUseAlpacaAPI: Bool {
        hasCredentials && credentialsStatus.isConnected
    }

    var isCurrentAccountOAuthAuthorized: Bool {
        activeAccountContext != nil
    }

    func isBrokerFeatureEnabled(_ feature: BrokerFeature) -> Bool {
        brokerRuntime.isEnabled(feature)
    }

    var credentialGateState: CredentialGateState {
        guard isCredentialBootstrapComplete else {
            return .loading
        }

        guard hasCredentials || isGuestSession else {
            return .requiresCredentials
        }

        return .unlocked
    }

    var trimmedLogoDevAPIKey: String {
        logoDevAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func reloadPersistedSessionPreservingInMemory() {
        do {
            vicuSession = try services.vicuSessionStore.load()
        } catch {
            return
        }
    }

    var preferredLocale: Locale {
        appLanguage.locale
    }

    var activeBrokerPrecision: BrokerPrecision {
        let provider = activeAccountContext?.brokerProvider ?? .alpaca
        return brokerPrecisions[provider] ?? BrokerPrecision.defaultPrecision(for: provider)
    }

    func precision(for provider: BrokerProvider?) -> BrokerPrecision {
        let resolved = provider ?? activeAccountContext?.brokerProvider ?? .alpaca
        return brokerPrecisions[resolved] ?? BrokerPrecision.defaultPrecision(for: resolved)
    }

    deinit {
        AppPrecision.resetIfOwned(by: ObjectIdentifier(self))
    }

    func syncActiveBrokerPrecision() {
        AppPrecision.update(
            activeProvider: activeAccountContext?.brokerProvider,
            precisions: brokerPrecisions,
            ownerID: ObjectIdentifier(self)
        )
        brokerRuntime.setPrecision(activeBrokerPrecision)
    }

    func applyBrokerPrecisions(_ remote: [BrokerProvider: BrokerPrecision]) {
        guard !remote.isEmpty else {
            return
        }
        var next = brokerPrecisions
        var changed = false
        for (provider, rule) in remote {
            let normalized = rule.normalized()
            if next[provider] != normalized {
                next[provider] = normalized
                changed = true
            }
        }
        guard changed else {
            return
        }
        brokerPrecisions = next
        persistBrokerPrecisions(next)
        syncActiveBrokerPrecision()
    }

    func applyBrokerPrecision(_ rule: BrokerPrecision, for provider: BrokerProvider) {
        applyBrokerPrecisions([provider: rule])
    }

    func refreshBrokerPrecisions() async {
        guard vicuSession != nil else {
            return
        }
        if let fetched = try? await services.brokerage.getBrokerPrecisions(), !fetched.isEmpty {
            applyBrokerPrecisions(fetched)
        }
    }

    private static func loadBrokerPrecisions(from store: any AppConfigurationStoring) -> [BrokerProvider: BrokerPrecision] {
        let stored = store.value(for: AppConfigurationKeys.Trading.brokerPrecisions)
        var merged = BrokerPrecision.defaultMap
        for (rawProvider, rule) in stored {
            if let provider = BrokerProvider(rawValue: rawProvider) {
                merged[provider] = rule.normalized()
            }
        }
        return merged
    }

    private func persistBrokerPrecisions(_ map: [BrokerProvider: BrokerPrecision]) {
        var raw: [String: BrokerPrecision] = [:]
        for (provider, rule) in map {
            raw[provider.rawValue] = rule.normalized()
        }
        services.configurationStore.setValue(raw, for: AppConfigurationKeys.Trading.brokerPrecisions)
    }
}
