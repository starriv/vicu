import Foundation

enum APIPaths {
    static func encodedPathSegment(_ value: String) -> String {
        var allowedCharacters = CharacterSet.urlPathAllowed
        allowedCharacters.remove(charactersIn: "/")
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedValue.addingPercentEncoding(withAllowedCharacters: allowedCharacters) ?? trimmedValue
    }

    enum AlpacaTrading {
        static let paperBaseURL = URL(string: "https://paper-api.alpaca.markets")!
        static let liveBaseURL = URL(string: "https://api.alpaca.markets")!

        static let account = "v2/account"
        static let accountActivities = "v2/account/activities"
        static let assets = "v2/assets"
        static let marketClock = "v3/clock"
        static let optionContracts = "v2/options/contracts"
        static let positions = "v2/positions"
        static let orders = "v2/orders"
        static let watchlists = "v2/watchlists"
        static let portfolioHistory = "v2/account/portfolio/history"

        static func asset(_ symbolOrAssetID: String) -> String {
            "v2/assets/\(APIPaths.encodedPathSegment(symbolOrAssetID))"
        }

        static func marketCalendar(_ market: String) -> String {
            "v3/calendar/\(APIPaths.encodedPathSegment(market))"
        }

        static func position(_ symbolOrAssetID: String) -> String {
            "v2/positions/\(APIPaths.encodedPathSegment(symbolOrAssetID))"
        }

        static func order(_ id: String) -> String {
            "v2/orders/\(APIPaths.encodedPathSegment(id))"
        }

        static func watchlist(_ id: String) -> String {
            "v2/watchlists/\(APIPaths.encodedPathSegment(id))"
        }

        static func watchlistSymbol(id: String, symbol: String) -> String {
            let normalizedSymbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            return "v2/watchlists/\(APIPaths.encodedPathSegment(id))/\(APIPaths.encodedPathSegment(normalizedSymbol))"
        }
    }

    enum AlpacaMarketData {
        static let baseURL = URL(string: "https://data.alpaca.markets")!

        static let stockSnapshots = "v2/stocks/snapshots"
        static let stockLatestQuotes = "v2/stocks/quotes/latest"
        static let stockLatestBars = "v2/stocks/bars/latest"
        static let stockQuotes = "v2/stocks/quotes"
        static let stockBars = "v2/stocks/bars"
        static let optionSnapshots = "v1beta1/options/snapshots"
        static let optionBars = "v1beta1/options/bars"
        static let optionTrades = "v1beta1/options/trades"
        static let optionLatestTrades = "v1beta1/options/trades/latest"
        static let news = "v1beta1/news"
        static let stockMovers = "v1beta1/screener/stocks/movers"
        static let mostActiveStocks = "v1beta1/screener/stocks/most-actives"

        static func stockLatestTrade(symbol: String) -> String {
            "v2/stocks/\(APIPaths.encodedPathSegment(symbol))/trades/latest"
        }

        static func optionChainSnapshots(underlyingSymbol: String) -> String {
            "v1beta1/options/snapshots/\(APIPaths.encodedPathSegment(underlyingSymbol))"
        }
    }

    enum AlpacaStreams {
        static let marketDataBaseURL = URL(string: "wss://stream.data.alpaca.markets")!
        static let activityEvents = "v2beta1/events/activities"
        static let tradeEvents = "v2beta1/events/trades"

        static func marketDataStreamPath(feed: AlpacaMarketDataFeed) -> String {
            switch feed {
            case .iex, .sip, .delayedSIP:
                "v2/\(feed.rawValue)"
            case .boats, .overnight:
                "v1beta1/\(feed.rawValue)"
            case .vicuServer:
                "v2/iex"
            }
        }
    }

    enum VicuServer {
        static let defaultBaseURL = URL(string: "https://api.vicu.trading")!
        static let defaultCallbackScheme = "vicu"

        static var resolvedBaseURL: URL {
            #if DEBUG
            if let override = ProcessInfo.processInfo.environment["VICU_SERVER_URL"]?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !override.isEmpty,
               let url = URL(string: override) {
                return url
            }
            #endif
            if let plistURL = (Bundle.main.object(forInfoDictionaryKey: "VicuServerBaseURL") as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !plistURL.isEmpty,
               let url = URL(string: plistURL) {
                return url
            }
            return defaultBaseURL
        }

        static func webSocketBaseURL(from httpBaseURL: URL) -> URL {
            guard var components = URLComponents(url: httpBaseURL, resolvingAgainstBaseURL: false) else {
                return URL(string: "wss://api.vicu.trading")!
            }
            if components.scheme == "http" {
                components.scheme = "ws"
            } else {
                components.scheme = "wss"
            }
            return components.url ?? URL(string: "wss://api.vicu.trading")!
        }

        static func webSocketQuotesURL(from httpBaseURL: URL) -> URL? {
            webSocketBaseURL(from: httpBaseURL).appendingPathComponent(Market.quotesWebSocket)
        }

        enum Auth {
            static let startAlpacaOAuth = "vicu.auth.v1.AuthService/StartAlpacaOAuth"
            static let loginWithAlpacaOAuth = "vicu.auth.v1.AuthService/LoginWithAlpacaOAuth"
            static let startLinkAlpacaOAuth = "vicu.auth.v1.AuthService/StartLinkAlpacaOAuth"
            static let linkAlpacaOAuth = "vicu.auth.v1.AuthService/LinkAlpacaOAuth"
            static let startBrokerOAuth = "vicu.auth.v1.AuthService/StartBrokerOAuth"
            static let loginWithBrokerOAuth = "vicu.auth.v1.AuthService/LoginWithBrokerOAuth"
            static let startLinkBrokerOAuth = "vicu.auth.v1.AuthService/StartLinkBrokerOAuth"
            static let linkBrokerOAuth = "vicu.auth.v1.AuthService/LinkBrokerOAuth"
            static let unlinkIdentity = "vicu.auth.v1.AuthService/UnlinkIdentity"
            static let deleteAccount = "vicu.auth.v1.AuthService/DeleteAccount"
            static let refresh = "vicu.auth.v1.AuthService/Refresh"
            static let logout = "vicu.auth.v1.AuthService/Logout"
            static let getMe = "vicu.auth.v1.AuthService/GetMe"
        }

        enum Trading {
            static let getAccount = "vicu.app.v1.TradingService/GetAccount"
            static let getPortfolioHistory = "vicu.app.v1.TradingService/GetPortfolioHistory"
            static let listPositions = "vicu.app.v1.TradingService/ListPositions"
            static let closePosition = "vicu.app.v1.TradingService/ClosePosition"
            static let listOrders = "vicu.app.v1.TradingService/ListOrders"
            static let getOrder = "vicu.app.v1.TradingService/GetOrder"
            static let placeOrder = "vicu.app.v1.TradingService/PlaceOrder"
            static let replaceOrder = "vicu.app.v1.TradingService/ReplaceOrder"
            static let cancelOrder = "vicu.app.v1.TradingService/CancelOrder"
            static let getAsset = "vicu.app.v1.TradingService/GetAsset"
            static let getMarketSchedule = "vicu.app.v1.TradingService/GetMarketSchedule"
            static let listWatchlists = "vicu.app.v1.TradingService/ListWatchlists"
            static let getWatchlist = "vicu.app.v1.TradingService/GetWatchlist"
            static let createWatchlist = "vicu.app.v1.TradingService/CreateWatchlist"
            static let updateWatchlist = "vicu.app.v1.TradingService/UpdateWatchlist"
            static let deleteWatchlist = "vicu.app.v1.TradingService/DeleteWatchlist"
            static let addWatchlistSymbol = "vicu.app.v1.TradingService/AddWatchlistSymbol"
            static let removeWatchlistSymbol = "vicu.app.v1.TradingService/RemoveWatchlistSymbol"
        }

        enum Market {
            static let getQuotes = "vicu.app.v1.MarketService/GetQuotes"
            static let getCandlesticks = "vicu.app.v1.MarketService/GetCandlesticks"
            static let getIntraday = "vicu.app.v1.MarketService/GetIntraday"
            static let getDepth = "vicu.app.v1.MarketService/GetDepth"
            static let getTrades = "vicu.app.v1.MarketService/GetTrades"
            static let getStaticInfo = "vicu.app.v1.MarketService/GetStaticInfo"
            static let getOptionChainExpiries = "vicu.app.v1.MarketService/GetOptionChainExpiries"
            static let getOptionChain = "vicu.app.v1.MarketService/GetOptionChain"
            static let getOptionQuotes = "vicu.app.v1.MarketService/GetOptionQuotes"
            static let quotesWebSocket = "ws/v1/market/quotes"
        }

        enum Themes {
            static let listThemes = "vicu.app.v1.ThemeService/ListThemes"
            static let getTheme = "vicu.app.v1.ThemeService/GetTheme"
        }

        enum Companies {
            static let searchCompanies = "vicu.app.v1.CompanyService/SearchCompanies"
            static let batchGetCompanyBriefs = "vicu.app.v1.CompanyService/BatchGetCompanyBriefs"
        }

        enum MarketIntelligence {
            static let getMarketPulse = "vicu.app.v1.MarketIntelligenceService/GetMarketPulse"
            static let getThemeBrief = "vicu.app.v1.MarketIntelligenceService/GetThemeBrief"
            static let getStockInsight = "vicu.app.v1.MarketIntelligenceService/GetStockInsight"
            static let getMarketTemperature = "vicu.app.v1.MarketIntelligenceService/GetMarketTemperature"
        }

        enum Assistant {
            static let getAssistantConfig = "vicu.app.v1.AssistantService/GetAssistantConfig"
            static let streamAnswer = "vicu.app.v1.AssistantService/StreamAnswer"
        }
    }
}
