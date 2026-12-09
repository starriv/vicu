import Foundation
import RxSwift

extension AppModel {
    func streamAssetMarketData(
        symbol: String,
        feed: AlpacaMarketDataFeed = .iex,
        channels: Set<AlpacaRealtimeChannel> = AlpacaRealtimeChannel.assetDetail
    ) throws -> Observable<AssetRealtimeEvent> {
        guard activeAccountContext != nil else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        return services.vicuMarketStream.stream(symbol: symbol, includeDepth: channels.contains(.quotes))
    }

    func streamAssetMarketData(
        symbols: [String],
        feed: AlpacaMarketDataFeed = .iex,
        channels: Set<AlpacaRealtimeChannel> = AlpacaRealtimeChannel.assetDetail
    ) throws -> Observable<AssetRealtimeEvent> {
        guard activeAccountContext != nil else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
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

        let streams = normalizedSymbols.map { symbol in
            services.vicuMarketStream.stream(symbol: symbol)
        }

        return Observable.merge(streams)
    }

    func streamTradeQuoteEvents(symbol: String, feed: AlpacaMarketDataFeed = .iex) throws -> Observable<AssetRealtimeEvent> {
        guard activeAccountContext != nil else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        return services.vicuMarketStream.stream(symbol: symbol, includeDepth: true)
    }
}
