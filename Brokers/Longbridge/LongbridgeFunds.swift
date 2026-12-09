import Foundation

/// `vicu.app.v1.LongbridgeFunds`: cash by currency, the margin risk grade and the financing limit.
struct LongbridgeFunds: Sendable, Equatable {
    enum RiskLevel: Sendable, Equatable {
        case safe, medium, warning, danger
    }

    struct CashBalance: Sendable, Equatable, Identifiable {
        let currency: String
        let available: Decimal?
        let frozen: Decimal?
        let settling: Decimal?
        let withdrawable: Decimal?

        var id: String { currency }
    }

    /// The currency of `marginCall` and the financing amounts.
    let currency: String
    let cashBalances: [CashBalance]
    let riskLevel: RiskLevel?
    let marginCall: Decimal?
    let financingLimit: Decimal?
    let financingRemaining: Decimal?

    /// The used part of the financing limit, when both ends are known.
    var financingUsed: Decimal? {
        guard let financingLimit, let financingRemaining else { return nil }
        return max(financingLimit - financingRemaining, 0)
    }

    static let placeholder = LongbridgeFunds(
        currency: "USD",
        cashBalances: [
            CashBalance(currency: "USD", available: 10_000, frozen: 0, settling: 0, withdrawable: 10_000),
        ],
        riskLevel: .safe,
        marginCall: 0,
        financingLimit: 10_000,
        financingRemaining: 10_000
    )
}

// MARK: - Wire format (proto3 JSON)

struct GetLongbridgeFundsRequestDTO: Encodable, Sendable {
    let identityId: String
}

struct GetLongbridgeFundsResponseDTO: Decodable, Sendable {
    let funds: LongbridgeFundsDTO?
}

struct LongbridgeFundsDTO: Decodable, Sendable {
    struct CashBalanceDTO: Decodable, Sendable {
        var currency: String?
        var available: String?
        var frozen: String?
        var settling: String?
        var withdrawable: String?
    }

    var currency: String?
    var cashBalances: [CashBalanceDTO]?
    var riskLevel: String?
    var marginCall: String?
    var financingLimit: String?
    var financingRemaining: String?

    func toModel() -> LongbridgeFunds {
        LongbridgeFunds(
            currency: Self.code(currency) ?? "USD",
            cashBalances: (cashBalances ?? []).compactMap { balance in
                guard let code = Self.code(balance.currency) else { return nil }
                return LongbridgeFunds.CashBalance(
                    currency: code,
                    available: NumberParser.decimal(from: balance.available),
                    frozen: NumberParser.decimal(from: balance.frozen),
                    settling: NumberParser.decimal(from: balance.settling),
                    withdrawable: NumberParser.decimal(from: balance.withdrawable)
                )
            },
            riskLevel: Self.riskLevel(riskLevel),
            marginCall: NumberParser.decimal(from: marginCall),
            financingLimit: NumberParser.decimal(from: financingLimit),
            financingRemaining: NumberParser.decimal(from: financingRemaining)
        )
    }

    private static func code(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value.uppercased()
    }

    private static func riskLevel(_ value: String?) -> LongbridgeFunds.RiskLevel? {
        switch value {
        case "LONGBRIDGE_RISK_LEVEL_SAFE": .safe
        case "LONGBRIDGE_RISK_LEVEL_MEDIUM": .medium
        case "LONGBRIDGE_RISK_LEVEL_WARNING": .warning
        case "LONGBRIDGE_RISK_LEVEL_DANGER": .danger
        default: nil
        }
    }
}

enum LongbridgeAPIPaths {
    static let getFunds = "vicu.app.v1.LongbridgeService/GetLongbridgeFunds"
    static let estimateOrderLimits = "vicu.app.v1.LongbridgeService/EstimateLongbridgeOrderLimits"
}

// MARK: - Order limits (proto3 JSON)

struct EstimateLongbridgeOrderLimitsRequestDTO: Encodable, Sendable {
    let identityId: String
    let symbol: String
    let side: String
    let price: String

    init(identityID: String, symbol: String, side: OrderSide, price: Decimal) {
        identityId = identityID
        self.symbol = symbol
        self.side = side == .buy ? "ORDER_SIDE_BUY" : "ORDER_SIDE_SELL"
        self.price = NSDecimalNumber(decimal: price).stringValue
    }
}

struct EstimateLongbridgeOrderLimitsResponseDTO: Decodable, Sendable {
    struct LimitsDTO: Decodable, Sendable {
        var maxCashBuyQty: String?
        var maxMarginBuyQty: String?
        var maxShortQty: String?
    }

    var limits: LimitsDTO?

    func toModel() -> BrokerOrderLimits {
        BrokerOrderLimits(
            maxCashBuyQuantity: NumberParser.decimal(from: limits?.maxCashBuyQty),
            maxMarginBuyQuantity: NumberParser.decimal(from: limits?.maxMarginBuyQty),
            maxShortQuantity: NumberParser.decimal(from: limits?.maxShortQty)
        )
    }
}
