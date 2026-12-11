import SwiftUI

enum AppPriceTextNotation: Equatable {
    case standard
    case compact
}

struct AppPriceText: View {
    @Environment(BrokerRuntime.self) private var brokerRuntime: BrokerRuntime?
    let value: Decimal?
    let currencyCode: String
    let fractionLength: Int?
    let priceCategory: PositionAssetCategory?
    let placeholder: String
    let font: Font
    let minimumScaleFactor: CGFloat
    let isAnimated: Bool
    let animationDuration: Double
    let isSigned: Bool
    let notation: AppPriceTextNotation
    let usesCompactFormatting: Bool

    @_disfavoredOverload
    init(
        _ value: Decimal?,
        currencyCode: String = "USD",
        fractionLength: Int? = nil,
        priceCategory: PositionAssetCategory? = nil,
        placeholder: String = AppFormatter.placeholder,
        font: Font,
        minimumScaleFactor: CGFloat = 0.8,
        isAnimated: Bool = false,
        animationDuration: Double = 0.18,
        isSigned: Bool = false,
        notation: AppPriceTextNotation = .standard,
        usesCompactFormatting: Bool = true
    ) {
        self.value = value
        self.currencyCode = currencyCode
        self.fractionLength = fractionLength
        self.priceCategory = priceCategory
        self.placeholder = placeholder
        self.font = font
        self.minimumScaleFactor = minimumScaleFactor
        self.isAnimated = isAnimated
        self.animationDuration = animationDuration
        self.isSigned = isSigned
        self.notation = notation
        self.usesCompactFormatting = usesCompactFormatting
    }

    init(
        _ value: Double?,
        currencyCode: String = "USD",
        fractionLength: Int? = nil,
        priceCategory: PositionAssetCategory? = nil,
        placeholder: String = AppFormatter.placeholder,
        font: Font,
        minimumScaleFactor: CGFloat = 0.8,
        isAnimated: Bool = false,
        animationDuration: Double = 0.18,
        isSigned: Bool = false,
        notation: AppPriceTextNotation = .standard,
        usesCompactFormatting: Bool = true
    ) {
        self.init(
            AppPrecision.decimal(from: value),
            currencyCode: currencyCode,
            fractionLength: fractionLength,
            priceCategory: priceCategory,
            placeholder: placeholder,
            font: font,
            minimumScaleFactor: minimumScaleFactor,
            isAnimated: isAnimated,
            animationDuration: animationDuration,
            isSigned: isSigned,
            notation: notation,
            usesCompactFormatting: usesCompactFormatting
        )
    }

    init(
        _ value: String?,
        currencyCode: String = "USD",
        fractionLength: Int? = nil,
        priceCategory: PositionAssetCategory? = nil,
        placeholder: String = AppFormatter.placeholder,
        font: Font,
        minimumScaleFactor: CGFloat = 0.8,
        isAnimated: Bool = false,
        animationDuration: Double = 0.18,
        isSigned: Bool = false,
        notation: AppPriceTextNotation = .standard,
        usesCompactFormatting: Bool = true
    ) {
        self.init(
            NumberParser.decimal(from: value),
            currencyCode: currencyCode,
            fractionLength: fractionLength,
            priceCategory: priceCategory,
            placeholder: placeholder,
            font: font,
            minimumScaleFactor: minimumScaleFactor,
            isAnimated: isAnimated,
            animationDuration: animationDuration,
            isSigned: isSigned,
            notation: notation,
            usesCompactFormatting: usesCompactFormatting
        )
    }

    private var activePrecision: BrokerPrecision {
        brokerRuntime?.precision ?? AppPrecision.current
    }

    private var resolvedFractionLength: Int {
        if let fractionLength {
            return max(0, fractionLength)
        }
        if let priceCategory, let value {
            return activePrecision.priceDecimals(for: value, category: priceCategory)
        }
        return activePrecision.moneyDecimals
    }

    private var animationDoubleValue: Double {
        guard let value else {
            return 0
        }
        return NSDecimalNumber(decimal: AppPrecision.truncate(value, scale: resolvedFractionLength)).doubleValue
    }

    var body: some View {
        Text(priceText)
            .font(font)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(minimumScaleFactor)
            .contentTransition(isAnimated ? .numericText(value: animationDoubleValue) : .identity)
            .animation(isAnimated ? .snappy(duration: animationDuration) : nil, value: animationDoubleValue)
            .transaction { transaction in
                if !isAnimated {
                    transaction.animation = nil
                }
            }
            .accessibilityLabel(accessibilityText)
    }

    private var priceText: String {
        let precision = activePrecision
        let scale = resolvedFractionLength
        if isSigned {
            if notation == .compact {
                return AppFormatter.signedCompactMoney(
                    value,
                    currencyCode: currencyCode,
                    standardFractionLength: scale,
                    usesCompactFormatting: usesCompactFormatting,
                    precision: precision,
                    placeholder: placeholder
                )
            }

            return AppFormatter.signedMoney(
                value,
                currencyCode: currencyCode,
                fractionLength: scale,
                precision: precision,
                placeholder: placeholder
            )
        }

        if notation == .compact {
            return AppFormatter.compactMoney(
                value,
                currencyCode: currencyCode,
                standardFractionLength: scale,
                usesCompactFormatting: usesCompactFormatting,
                precision: precision,
                placeholder: placeholder
            )
        }

        return AppFormatter.money(
            value,
            currencyCode: currencyCode,
            fractionLength: scale,
            precision: precision,
            placeholder: placeholder
        )
    }

    private var accessibilityText: String {
        let precision = activePrecision
        let scale = resolvedFractionLength
        if isSigned {
            return AppFormatter.signedMoney(
                value,
                currencyCode: currencyCode,
                fractionLength: scale,
                precision: precision,
                placeholder: placeholder
            )
        }

        return AppFormatter.money(
            value,
            currencyCode: currencyCode,
            fractionLength: scale,
            precision: precision,
            placeholder: placeholder
        )
    }
}
