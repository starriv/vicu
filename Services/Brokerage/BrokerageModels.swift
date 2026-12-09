import Foundation

/// The funds of a brokerage account, the same for every broker (`vicu.app.v1.BrokerageAccount`).
/// An amount is `nil` when the server could not tell it, never a made-up zero.
struct BrokerageAccount: Sendable, Equatable {
    let identityID: String
    let provider: BrokerProvider?
    let environment: TradeEnvironment?
    let accountNumber: String
    /// The currency every amount is expressed in.
    let currency: String
    /// Cash plus holdings.
    let netAssets: Decimal?
    /// Negative when the account borrows on margin.
    let cash: Decimal?
    let buyingPower: Decimal?
    let longMarketValue: Decimal?
    /// Not negative.
    let shortMarketValue: Decimal?
    let dayProfitLoss: Decimal?
    let unrealizedProfitLoss: Decimal?
    let initialMargin: Decimal?
    let maintenanceMargin: Decimal?
    /// Whether orders can be placed for this account right now.
    let canTrade: Bool

    /// Whether the account carries any margin requirement worth showing.
    var hasMargin: Bool {
        [initialMargin, maintenanceMargin].contains { ($0 ?? 0) != 0 }
    }
}

struct BrokeragePortfolio: Sendable, Equatable {
    let account: BrokerageAccount
    let holdings: [Holding]
}

// MARK: - Wire format (proto3 JSON)

struct GetPortfolioRequestDTO: Encodable, Sendable {
    let identityId: String
}

struct GetPortfolioResponseDTO: Decodable, Sendable {
    let account: BrokerageAccountDTO?
    let holdings: [HoldingDTO]?
}

/// `vicu.app.v1.Holding`, valued by the server from its own quotes so it means the same for every broker.
struct HoldingDTO: Decodable, Sendable {
    var symbol: String?
    var name: String?
    var assetClass: String?
    var market: String?
    var currency: String?
    var side: String?
    var quantity: String?
    var availableQuantity: String?
    var averageCost: String?
    var multiplier: String?
    var lastPrice: String?
    var previousClose: String?
    var marketValue: String?
    var costBasis: String?
    var unrealizedProfitLoss: String?
    var unrealizedProfitLossRatio: String?
    var dayProfitLoss: String?
    var dayChangeRatio: String?

    /// `nil` for a holding without a symbol, which nothing can show or act on.
    func toModel() -> Holding? {
        guard let symbol = symbol?.trimmingCharacters(in: .whitespacesAndNewlines), !symbol.isEmpty else {
            return nil
        }
        let market = market?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return Holding(
            assetID: nil,
            symbol: symbol,
            // Only a non-US market code says anything the app uses (read-only holdings);
            // for US symbols the logo and ETF lookups fall back to the symbol catalog.
            exchange: (market?.isEmpty == false && market != "US") ? market : nil,
            assetClass: Self.assetClass(assetClass),
            assetMarginable: nil,
            quantity: VicuProtoJSON.canonicalDecimalString(quantity),
            quantityAvailable: VicuProtoJSON.canonicalDecimalString(availableQuantity),
            averageEntryPrice: VicuProtoJSON.canonicalDecimalString(averageCost),
            side: Self.side(side),
            marketValue: VicuProtoJSON.canonicalDecimalString(marketValue),
            costBasis: VicuProtoJSON.canonicalDecimalString(costBasis),
            unrealizedPL: VicuProtoJSON.canonicalDecimalString(unrealizedProfitLoss),
            unrealizedPLPC: VicuProtoJSON.canonicalDecimalString(unrealizedProfitLossRatio),
            unrealizedIntradayPL: VicuProtoJSON.canonicalDecimalString(dayProfitLoss),
            unrealizedIntradayPLPC: intradayRatio,
            currentPrice: VicuProtoJSON.canonicalDecimalString(lastPrice),
            lastDayPrice: VicuProtoJSON.canonicalDecimalString(previousClose),
            changeToday: VicuProtoJSON.canonicalDecimalString(dayChangeRatio),
            currency: currency?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().nilIfEmpty
        )
    }

    /// Today's P&L over what the holding was worth when the day started: the previous close for a
    /// position held overnight, the entry cost for one opened today. Both equal the current value
    /// minus today's P&L, so no open date is needed; a short gains when the price falls.
    private var intradayRatio: String? {
        guard let dayPL = NumberParser.decimal(from: dayProfitLoss),
              let marketValue = NumberParser.decimal(from: marketValue) else {
            return nil
        }
        let base = abs(marketValue - dayPL)
        guard base != 0 else { return nil }
        return NSDecimalNumber(decimal: dayPL / base).stringValue
    }

    private static func assetClass(_ value: String?) -> String? {
        switch value {
        case "ASSET_CLASS_EQUITY": "us_equity"
        case "ASSET_CLASS_OPTION": "us_option"
        case "ASSET_CLASS_CRYPTO": "crypto"
        default: nil
        }
    }

    private static func side(_ value: String?) -> String? {
        switch value {
        case "HOLDING_SIDE_LONG": "long"
        case "HOLDING_SIDE_SHORT": "short"
        default: nil
        }
    }
}

struct BrokerageAccountDTO: Decodable, Sendable {
    var identityId: String?
    var provider: String?
    var env: String?
    var accountNumber: String?
    var currency: String?
    var netAssets: String?
    var cash: String?
    var buyingPower: String?
    var longMarketValue: String?
    var shortMarketValue: String?
    var dayProfitLoss: String?
    var unrealizedProfitLoss: String?
    var initialMargin: String?
    var maintenanceMargin: String?
    var canTrade: Bool?

    func toModel() -> BrokerageAccount {
        BrokerageAccount(
            identityID: identityId ?? "",
            provider: Self.provider(provider),
            environment: Self.environment(env),
            accountNumber: accountNumber?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            currency: currency?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().nilIfEmpty ?? "USD",
            netAssets: NumberParser.decimal(from: netAssets),
            cash: NumberParser.decimal(from: cash),
            buyingPower: NumberParser.decimal(from: buyingPower),
            longMarketValue: NumberParser.decimal(from: longMarketValue),
            shortMarketValue: NumberParser.decimal(from: shortMarketValue),
            dayProfitLoss: NumberParser.decimal(from: dayProfitLoss),
            unrealizedProfitLoss: NumberParser.decimal(from: unrealizedProfitLoss),
            initialMargin: NumberParser.decimal(from: initialMargin),
            maintenanceMargin: NumberParser.decimal(from: maintenanceMargin),
            canTrade: canTrade ?? false
        )
    }

    private static func provider(_ value: String?) -> BrokerProvider? {
        guard let value else { return nil }
        return BrokerProvider(rawValue: value.replacingOccurrences(of: "BROKER_PROVIDER_", with: "").lowercased())
    }

    private static func environment(_ value: String?) -> TradeEnvironment? {
        guard let value else { return nil }
        return TradeEnvironment(rawValue: value.replacingOccurrences(of: "ACCOUNT_ENV_", with: "").lowercased())
    }
}

struct GetInstrumentRequestDTO: Encodable, Sendable {
    let symbol: String
}

struct GetInstrumentResponseDTO: Decodable, Sendable {
    let instrument: BrokerageInstrumentDTO?
}

struct BrokerageInstrumentDTO: Decodable, Sendable {
    var symbol: String?
    var name: String?
    var exchange: String?
    var assetClass: String?
    var active: Bool?

    func toAlpacaAsset() -> AlpacaAsset {
        let normalizedSymbol = symbol?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
        // proto3 JSON omits `active` when false, so a missing value means delisted or halted.
        let isActive = active ?? false
        return AlpacaAsset(
            id: normalizedSymbol,
            assetClass: Self.assetClass(assetClass),
            exchange: exchange?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            symbol: normalizedSymbol,
            name: name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            status: isActive ? "active" : "inactive",
            tradable: isActive,
            marginable: nil,
            maintenanceMarginRequirement: nil,
            marginRequirementLong: nil,
            marginRequirementShort: nil,
            shortable: nil,
            easyToBorrow: nil,
            borrowStatus: nil,
            fractionable: nil,
            attributes: nil
        )
    }

    private static func assetClass(_ value: String?) -> String? {
        switch value {
        case "ASSET_CLASS_EQUITY": "us_equity"
        case "ASSET_CLASS_OPTION": "us_option"
        case "ASSET_CLASS_CRYPTO": "crypto"
        default: nil
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
