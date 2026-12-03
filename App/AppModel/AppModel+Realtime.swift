import Foundation
import RxSwift

extension AppModel {
    func streamAssetMarketData(
        symbol: String,
        feed: AlpacaMarketDataFeed = .iex,
        channels: Set<AlpacaRealtimeChannel> = AlpacaRealtimeChannel.assetDetail
    ) throws -> Observable<AssetRealtimeEvent> {
        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.apiKeyRequired(locale: appLanguage.locale))
        }

        if activeContext.usesVicuMarketData {
            return services.vicuMarketStream.stream(symbol: symbol, includeDepth: channels.contains(.quotes))
        }

        switch activeContext.route {
        case .direct(let credentials):
            return services.stockStream.stream(
                symbol: symbol,
                feed: feed,
                channels: channels,
                credentials: credentials
            )
        case .vicuManaged:
            return services.vicuMarketStream.stream(symbol: symbol, includeDepth: channels.contains(.quotes))
        }
    }

    func streamAssetMarketData(
        symbols: [String],
        feed: AlpacaMarketDataFeed = .iex,
        channels: Set<AlpacaRealtimeChannel> = AlpacaRealtimeChannel.assetDetail
    ) throws -> Observable<AssetRealtimeEvent> {
        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.apiKeyRequired(locale: appLanguage.locale))
        }

        var seenSymbols = Set<String>()
        let normalizedSymbols = symbols
            .map(normalizedMarketSymbol)
            .filter { symbol in
                !symbol.isEmpty && seenSymbols.insert(symbol).inserted
            }

        guard !normalizedSymbols.isEmpty else {
            return Observable.empty()
        }

        let streams: [Observable<AssetRealtimeEvent>]
        if activeContext.usesVicuMarketData {
            streams = normalizedSymbols.map { symbol in
                services.vicuMarketStream.stream(symbol: symbol)
            }
        } else {
            streams = switch activeContext.route {
            case .direct(let credentials):
                normalizedSymbols.map { symbol in
                    services.stockStream.stream(
                        symbol: symbol,
                        feed: feed,
                        channels: channels,
                        credentials: credentials
                    )
                }
            case .vicuManaged:
                normalizedSymbols.map { symbol in
                    services.vicuMarketStream.stream(symbol: symbol)
                }
            }
        }

        return Observable.merge(streams)
    }

    func streamTradeQuoteEvents(symbol: String, feed: AlpacaMarketDataFeed = .iex) throws -> Observable<AssetRealtimeEvent> {
        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.apiKeyRequired(locale: appLanguage.locale))
        }

        if activeContext.usesVicuMarketData {
            return services.vicuMarketStream.stream(symbol: symbol, includeDepth: true)
        }

        switch activeContext.route {
        case .direct(let credentials):
            return services.stockStream.stream(
                symbol: symbol,
                feed: feed,
                channels: AlpacaRealtimeChannel.tradeQuote,
                credentials: credentials
            )
        case .vicuManaged:
            return services.vicuMarketStream.stream(symbol: symbol, includeDepth: true)
        }
    }

    func startAccountEventListeners(credentials activeCredentials: AlpacaCredentials) {
        realtimeCoordinator.startListeners(credentials: activeCredentials)
    }

    func stopAccountEventListeners() {
        realtimeCoordinator.stopListeners()
    }
}
