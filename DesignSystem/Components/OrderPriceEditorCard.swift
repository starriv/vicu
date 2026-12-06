import SwiftUI

enum OrderPriceBookSelection: String, Hashable, Sendable {
    case bid
    case mid
    case ask
}

/// Price precision rules per asset class.
///
/// - Equities: $0.01 ticks at or above $1, $0.0001 below.
/// - Options: whole-cent prices only (Alpaca rejects sub-penny option limits).
/// - Crypto: up to 4 decimals at or above $1 and 9 below, so sub-cent coins stay editable.
enum OrderPricePrecision: Sendable {
    case equity
    case option
    case crypto

    func maxFractionDigits(for value: Decimal?) -> Int {
        switch self {
        case .option:
            return 2
        case .equity:
            if let value, value >= 1 { return 2 }
            return 4
        case .crypto:
            if let value, value >= 1 { return 4 }
            return 9
        }
    }

    var maxIntegerDigits: Int {
        switch self {
        case .option:
            4
        case .equity:
            TradeInputLimit.priceMaxIntegerDigits
        case .crypto:
            7
        }
    }

    var minimumPrice: Decimal {
        switch self {
        case .option:
            Decimal(string: "0.01")!
        case .equity:
            Decimal(string: "0.0001")!
        case .crypto:
            Decimal(string: "0.000000001")!
        }
    }

    func tick(for base: Decimal) -> Decimal {
        switch self {
        case .option:
            return Decimal(string: "0.01")!
        case .equity:
            return base >= 1 ? Decimal(string: "0.01")! : Decimal(string: "0.0001")!
        case .crypto:
            // About 0.01%–0.1% of the price, but never finer than the input precision.
            var magnitude = Decimal(1)
            while magnitude > base, magnitude > minimumPrice {
                magnitude /= 10
            }
            while magnitude * 10 <= base {
                magnitude *= 10
            }
            let tick = magnitude / 10_000
            let finest = Decimal(sign: .plus, exponent: -maxFractionDigits(for: base), significand: 1)
            return max(tick, finest)
        }
    }

    /// Keeps only the digits this asset class can submit; accepts `,` as the decimal separator.
    func sanitize(_ value: String) -> String {
        let normalized = value.replacingOccurrences(of: ",", with: ".")
        return TradeInputFormat.sanitize(
            normalized,
            maxIntegerDigits: maxIntegerDigits,
            maxFractionDigits: maxFractionDigits(for: NumberParser.decimal(from: normalized))
        )
    }

    func apiPriceText(_ value: Decimal) -> String {
        var copy = value
        var rounded = Decimal()
        NSDecimalRound(&rounded, &copy, maxFractionDigits(for: value), .plain)
        return NumberText.trimTrailingZeros(NSDecimalNumber(decimal: rounded).stringValue)
    }
}

/// Shared stepping and relative-delta calculations for equity, crypto, and option order prices.
enum OrderPriceStepping {
    static func stepPrice(
        currentText: String,
        fallbackReference: Decimal?,
        steps: Int,
        precision: OrderPricePrecision
    ) -> String? {
        guard steps != 0 else { return nil }
        let trimmed = NumberText.trimTrailingZeros(currentText)
        let current = NumberParser.decimal(from: trimmed).flatMap { $0 > 0 ? $0 : nil }
        guard let base = current ?? fallbackReference, base > 0 else {
            return nil
        }

        let tick = precision.tick(for: base)
        let next = max(precision.minimumPrice, base + tick * Decimal(steps))
        return precision.apiPriceText(next)
    }

    static func deltaFraction(priceText: String, referencePrice: Decimal?) -> Double? {
        guard let referencePrice,
              referencePrice > 0,
              let price = NumberParser.decimal(from: NumberText.trimTrailingZeros(priceText)),
              price > 0 else {
            return nil
        }

        let fraction = NSDecimalNumber(decimal: (price - referencePrice) / referencePrice).doubleValue
        guard fraction.isFinite, abs(fraction) >= 0.0001 else {
            return nil
        }
        return fraction
    }

    static func deltaDisplay(
        priceText: String,
        referencePrice: Decimal?,
        locale: Locale
    ) -> (text: String, tint: Color)? {
        guard let fraction = deltaFraction(priceText: priceText, referencePrice: referencePrice) else {
            return nil
        }

        let isPositive = fraction > 0
        let sign = isPositive ? "+" : ""
        let percentText = "\(sign)\(AppFormatter.percent(fraction, fractionLength: 2))"
        let label = L10n.Trade.limitVsMarket(percentText, locale: locale)
        let tint: Color = isPositive ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
        return (label, tint)
    }
}

enum OrderPriceFormatting {
    static func stockPrice(_ value: Decimal?, currencyCode: String = "USD") -> String {
        guard let value else {
            return AppFormatter.placeholder
        }

        let absValue = abs(NSDecimalNumber(decimal: value).doubleValue)
        let fractionLength = absValue > 0 && absValue < 1 ? 4 : 2
        return AppFormatter.money(value, currencyCode: currencyCode, fractionLength: fractionLength)
    }

    static func optionPrice(_ value: Decimal?) -> String {
        guard let value else {
            return AppFormatter.placeholder
        }

        let doubleValue = NSDecimalNumber(decimal: value).doubleValue
        return AppFormatter.money(value, fractionLength: OptionValueText.moneyFractionLength(for: doubleValue))
    }
}

/// System-keyboard numeric field that keeps the displayed text identical to the sanitized store value.
///
/// A plain `TextField(text: Binding(get:set:))` keeps showing rejected keystrokes (e.g. a third price decimal)
/// when the sanitized value equals the current store value, because no observable state changes and SwiftUI
/// never pushes the sanitized text back. This wrapper owns the editing text and always reconciles it.
struct TradeSanitizedTextField: View {
    let placeholder: String
    let value: String
    let sanitize: (String) -> String
    let commit: (String) -> Void

    @State private var text: String

    init(
        _ placeholder: String,
        value: String,
        sanitize: @escaping (String) -> String,
        commit: @escaping (String) -> Void
    ) {
        self.placeholder = placeholder
        self.value = value
        self.sanitize = sanitize
        self.commit = commit
        _text = State(initialValue: value)
    }

    var body: some View {
        TextField(placeholder, text: $text)
            .onChange(of: text) { _, newText in
                let sanitized = sanitize(newText)
                if sanitized != newText {
                    text = sanitized
                }
                if sanitized != value {
                    commit(sanitized)
                }
            }
            .onChange(of: value) { _, newValue in
                // External updates (steppers, presets, book chips, clear buttons, symbol reloads).
                if newValue != text {
                    text = newValue
                }
            }
    }
}

struct TradeLimitStepperButton: View {
    let systemImage: String
    let accessibilityLabel: String
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(isEnabled ? .primary : Color(.tertiaryLabel))
                .frame(width: 42, height: 42)
                .background(
                    Color(.tertiarySystemFill),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(TradeFlatPressButtonStyle())
        .accessibilityLabel(accessibilityLabel)
    }
}

struct TradeLimitBookChip: View {
    let title: String
    let price: Decimal?
    let currencyCode: String
    var isSelected: Bool = false
    var priceFormatter: ((Decimal?) -> String)? = nil
    let action: () -> Void

    private var activeSelected: Bool {
        isSelected && price != nil
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(titleColor)

                Text(formattedPrice)
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(priceColor)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .background(
                fillColor,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(TradeFlatPressButtonStyle())
        .disabled(price == nil)
        .accessibilityAddTraits(activeSelected ? .isSelected : [])
        .animation(.easeOut(duration: 0.14), value: activeSelected)
    }

    private var titleColor: Color {
        if price == nil {
            return Color(.tertiaryLabel)
        }
        return activeSelected ? Color(.systemBackground).opacity(0.78) : .secondary
    }

    private var priceColor: Color {
        if price == nil {
            return Color(.tertiaryLabel)
        }
        return activeSelected ? Color(.systemBackground) : .primary
    }

    private var fillColor: Color {
        if price == nil {
            return Color(.tertiarySystemFill).opacity(0.35)
        }
        return activeSelected ? Color.primary : Color(.tertiarySystemFill).opacity(0.72)
    }

    private var formattedPrice: String {
        if let priceFormatter {
            return priceFormatter(price)
        }
        return OrderPriceFormatting.stockPrice(price, currencyCode: currencyCode)
    }
}

/// Shared limit/trigger price editor card with `-`/`+` stepping, `Bid`/`Mid`/`Ask` quick-fills, and vs-market delta.
struct OrderPriceEditorCard<FocusField: Hashable>: View {
    let title: String
    let value: String
    var placeholder: String = "0.00"
    var prefix: String? = "$"
    var suffix: String? = nil
    let accentTint: Color
    let focusedField: FocusState<FocusField?>.Binding
    let focusValue: FocusField
    let deltaDisplay: (text: String, tint: Color)?
    let canStep: Bool
    var showsBookChips: Bool = true
    var bidPrice: Decimal? = nil
    var midPrice: Decimal? = nil
    var askPrice: Decimal? = nil
    var currencyCode: String = "USD"
    var priceFormatter: ((Decimal?) -> String)? = nil
    @Binding var selectedBookChip: OrderPriceBookSelection?
    let sanitize: (String) -> String
    let onCommitText: (String) -> Void
    let onStep: (Int) -> Void
    let onSelectBookChip: (OrderPriceBookSelection) -> Void

    @Environment(\.locale) private var locale

    private var isFocused: Bool {
        focusedField.wrappedValue == focusValue
    }

    private var hasPrice: Bool {
        !value.isEmpty
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isFocused ? .primary : .secondary)

                Spacer(minLength: 8)

                if let deltaDisplay {
                    Text(deltaDisplay.text)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(deltaDisplay.tint)
                        .lineLimit(1)
                }
            }
            .frame(minHeight: 20)

            HStack(spacing: 12) {
                TradeLimitStepperButton(
                    systemImage: "minus",
                    accessibilityLabel: L10n.Trade.limitDecreasePrice(locale: locale)
                ) {
                    TradeKeypadHaptics.keyTap()
                    selectedBookChip = nil
                    onStep(-1)
                }
                .disabled(!canStep)

                HStack(alignment: .center, spacing: 2) {
                    if let prefix, !prefix.isEmpty {
                        Text(verbatim: prefix)
                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                            .foregroundStyle(hasPrice ? .secondary : Color(.tertiaryLabel))
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    TradeSanitizedTextField(
                        placeholder,
                        value: value,
                        sanitize: sanitize
                    ) { sanitized in
                        selectedBookChip = nil
                        onCommitText(sanitized)
                    }
                    .keyboardType(.decimalPad)
                    .focused(focusedField, equals: focusValue)
                    .multilineTextAlignment(.center)
                    .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.primary)
                    .tint(accentTint)
                    .frame(maxWidth: .infinity)

                    if let suffix, !suffix.isEmpty {
                        Text(verbatim: suffix)
                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                            .foregroundStyle(hasPrice ? .secondary : Color(.tertiaryLabel))
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 50, alignment: .center)
                .contentShape(Rectangle())
                .onTapGesture {
                    focusedField.wrappedValue = focusValue
                }

                TradeLimitStepperButton(
                    systemImage: "plus",
                    accessibilityLabel: L10n.Trade.limitIncreasePrice(locale: locale)
                ) {
                    TradeKeypadHaptics.keyTap()
                    selectedBookChip = nil
                    onStep(1)
                }
                .disabled(!canStep)
            }

            if showsBookChips {
                HStack(spacing: 8) {
                    bookChip(title: L10n.Trade.limitBid(locale: locale), price: bidPrice, selection: .bid)
                    bookChip(title: L10n.Trade.limitMid(locale: locale), price: midPrice, selection: .mid)
                    bookChip(title: L10n.Trade.limitAsk(locale: locale), price: askPrice, selection: .ask)
                }
            }
        }
        .padding(16)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .overlay {
            if isFocused {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(accentTint.opacity(0.55), lineWidth: 1.5)
            }
        }
    }

    private func bookChip(
        title: String,
        price: Decimal?,
        selection: OrderPriceBookSelection
    ) -> some View {
        TradeLimitBookChip(
            title: title,
            price: price,
            currencyCode: currencyCode,
            isSelected: selectedBookChip == selection,
            priceFormatter: priceFormatter
        ) {
            TradeKeypadHaptics.selection()
            selectedBookChip = selection
            onSelectBookChip(selection)
            focusedField.wrappedValue = nil
        }
    }
}
