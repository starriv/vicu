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
    var mismatchedOAuthIdentity: VicuLinkedIdentity?
    var expiredOAuthIdentity: VicuLinkedIdentity?
    var oauthUpgradePrompt: OAuthUpgradePromptRequest?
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
    /// Set by a Live Activity deep link (`vicu://order/<id>?action=cancel`); the
    /// orders list resolves it into the cancel confirmation sheet.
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
    var marketDataSourcePreference: MarketDataSourcePreference = .auto {
        didSet {
            guard marketDataSourcePreference != oldValue else { return }
            services.configurationStore.setValue(
                marketDataSourcePreference,
                for: AppConfigurationKeys.MarketData.sourcePreference
            )
            recomputeActiveAccountContext()
            services.stockStream.reset(credentials: nil)
            services.vicuMarketStream.reset()
            if let context = activeAccountContext {
                let overviewKey = AppPageCacheKeys.marketOverview(context: context)
                let favoritesKey = AppPageCacheKeys.marketFavorites(context: context)
                let pageCache = services.pageCache
                marketCacheQueue.async {
                    pageCache.removeValue(for: overviewKey)
                    pageCache.removeValue(for: favoritesKey)
                }
            }
            cachedMarketOverview = nil
            cachedMarketOverviewAt = nil
            favoriteMarketQuotesBySymbol = [:]
            favoriteMarketSymbolsUpdatedAt = nil
            watchlistsStore.resetQuotes()
            pageCacheRevision += 1
        }
    }
    var favoriteMarketSymbols: [String] = []
    var favoriteMarketAssetBySymbol: [String: AlpacaAsset] = [:]
    var favoriteMarketQuotesBySymbol: [String: MarketActiveSymbol] = [:]
    var cachedMarketOverview: MarketOverview?
    var isMarketOverviewFromStaleCache = false
    var investmentThemes: [InvestmentTheme] = []
    var investmentThemesUpdatedAt: Date?
    var isLoadingInvestmentThemes = false
    var hasLoadedInvestmentThemes = false
    var investmentThemesError: String?
    var themeDetailsBySlug: [String: InvestmentThemeDetail] = [:]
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
    var pageCacheRevision = 0
    var isLoadingFavoriteMarketSymbols = false
    var hasLoadedFavoriteMarketSymbols = false
    var favoriteMarketSymbolsError: String?
    var portfolio = PortfolioState()
    let watchlistsStore = WatchlistsStore()
    var lastError: String?
    var credentialMessage: String?

    @ObservationIgnored static let favoritesWatchlistName = "favorites"
    @ObservationIgnored let services: AppServices
    @ObservationIgnored var isInternalCredentialSync = false
    @ObservationIgnored var credentials: AlpacaCredentials? {
        didSet {
            guard !isInternalCredentialSync else { return }
            if let newValue = credentials, environment != newValue.environment {
                environment = newValue.environment
            }
            recomputeActiveAccountContext()
        }
    }
    @ObservationIgnored var verifiedDirectAccountIDs: [TradeEnvironment: String] = [:]
    @ObservationIgnored var oauthUpgradeContinuations: [UUID: CheckedContinuation<Bool, Never>] = [:]
    @ObservationIgnored var verifiedCredentialFingerprint: String?
    @ObservationIgnored var favoritesWatchlist: AlpacaWatchlist?
    @ObservationIgnored let marketCacheQueue = DispatchQueue(label: "vicu.market-page-cache", qos: .utility)
    @ObservationIgnored var favoriteCacheRevision = 0
    var cachedMarketOverviewAt: Date?
    @ObservationIgnored var favoriteMarketSymbolsUpdatedAt: Date?
    @ObservationIgnored var inFlightMarketOverviewTask: Task<MarketOverview, Error>?
    @ObservationIgnored var inFlightThemesTask: Task<[InvestmentTheme], Error>?
    @ObservationIgnored var inFlightThemeDetailTasks: [String: Task<InvestmentThemeDetail, Error>] = [:]
    @ObservationIgnored var inFlightStockInsightTasks: [String: Task<StockInsightFetch, Error>] = [:]
    @ObservationIgnored var inFlightMarketPulseTask: Task<CloudMarketPulse?, Error>?
    @ObservationIgnored var inFlightMarketTemperatureTask: Task<CloudMarketTemperature?, Error>?
    @ObservationIgnored var marketIntelGeneration = 0
    @ObservationIgnored var inFlightFavoriteSymbolsTask: Task<Void, Never>?
    @ObservationIgnored var inFlightFavoritesWatchlistTask: Task<AlpacaWatchlist, Error>?
    /// Bumped whenever the user mutates favorites so an overlapping refresh
    /// does not overwrite the newer optimistic or server-confirmed state.
    @ObservationIgnored var favoriteMutationGeneration = 0
    @ObservationIgnored var portfolioHistoryTask: Task<Void, Never>?
    @ObservationIgnored let assetCache = MarketAssetCache()
    @ObservationIgnored let searchCache = SearchDataCache()
    @ObservationIgnored let newsCache = NewsDataCache()
    @ObservationIgnored let optionCache = OptionDataCache()
    @ObservationIgnored var symbolOrdersCache: [String: TimedCacheEntry<[AlpacaOrder]>] = [:]
    @ObservationIgnored let symbolOrdersCacheTTL: TimeInterval = 60
    /// Page size for per-symbol order history; a full page means older orders were cut off.
    static let symbolOrdersFetchLimit = 500
    @ObservationIgnored var resolvedCompanyNameCache: [String: String] = [:]
    @ObservationIgnored var credentialOperationGeneration = 0
    @ObservationIgnored lazy var realtimeCoordinator: RealtimeEventCoordinator = RealtimeEventCoordinator(app: self)
    @ObservationIgnored lazy var liveActivities: LiveActivityCoordinator = LiveActivityCoordinator(app: self)

    init(services: AppServices = .live) {
        self.services = services
        let configurationStore = services.configurationStore
        self.environment = configurationStore.value(for: AppConfigurationKeys.App.tradeEnvironment)
        self.appearanceMode = configurationStore.value(for: AppConfigurationKeys.App.appearanceMode)
        self.appLanguage = configurationStore.value(for: AppConfigurationKeys.App.appLanguage)
        self.logoDevAPIKey = configurationStore.value(for: AppConfigurationKeys.Integrations.logoDevAPIKey)
        self.isLogoDevEnabled = configurationStore.value(for: AppConfigurationKeys.Integrations.isLogoDevEnabled)
        self.showsChartTradeMarkers = configurationStore.value(for: AppConfigurationKeys.Chart.showsTradeMarkers)
        self.allowsFractionalShares = configurationStore.value(for: AppConfigurationKeys.Trading.allowsFractionalShares)
        self.marketDataSourcePreference = configurationStore.value(for: AppConfigurationKeys.MarketData.sourcePreference)
        self.notificationPreferences = AppNotificationPreferences.load(from: configurationStore)
        self.liveActivitySettings = LiveActivitySettings.load(from: configurationStore)
        self.vicuSession = try? services.vicuSessionStore.load()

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

    var hasDirectCredentials: Bool {
        credentials != nil
    }

    var isCurrentAccountOAuthAuthorized: Bool {
        activeAccountContext?.isOAuthAuthorizedOnServer == true
    }

    var currentBrokerCapabilities: BrokerCapabilities {
        guard let activeAccountContext else {
            return .directAlpaca
        }
        return services.broker.capabilities(for: activeAccountContext)
    }

    var credentialGateState: CredentialGateState {
        guard isCredentialBootstrapComplete else {
            return .loading
        }

        guard hasCredentials, !credentialsStatus.blocksAuthenticatedRoutes else {
            return .requiresCredentials
        }

        return .unlocked
    }

    var maskedCredentialKeyID: String? {
        credentials?.maskedKeyID ?? activeAccountContext?.displayLabel
    }

    var directMaskedCredentialKeyID: String? {
        credentials?.maskedKeyID
    }

    var trimmedLogoDevAPIKey: String {
        logoDevAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var preferredLocale: Locale {
        appLanguage.locale
    }
}
