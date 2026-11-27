import SwiftUI

struct OrderSummaryListCard: View {
    let orders: [AlpacaOrder]
    var usesLazyStack = false
    var allowsNavigation = true
    @State private var selectedOrder: SelectedOrder?

    var body: some View {
        stack
            .padding(.horizontal, 16)
            .background(AppTheme.ColorToken.groupedSurface, in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous))
            .navigationDestination(item: $selectedOrder) { selectedOrder in
                OrderDetailView(order: selectedOrder.order)
            }
    }

    @ViewBuilder
    private var stack: some View {
        if usesLazyStack {
            LazyVStack(spacing: 0) {
                rows
            }
        } else {
            VStack(spacing: 0) {
                rows
            }
        }
    }

    @ViewBuilder
    private var rows: some View {
        let lastOrderID = orders.last?.id

        ForEach(orders) { order in
            if allowsNavigation {
                Button {
                    selectedOrder = SelectedOrder(order: order)
                } label: {
                    OrderSummaryRow(order: order, showsDisclosure: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                OrderSummaryRow(order: order)
            }

            if order.id != lastOrderID {
                Divider()
            }
        }
    }
}

private struct SelectedOrder: Identifiable, Hashable {
    let order: AlpacaOrder

    var id: String { order.id }

    static func == (lhs: SelectedOrder, rhs: SelectedOrder) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

struct OrderSummaryRow: View {
    @Environment(\.locale) private var locale

    let order: AlpacaOrder
    var showsDisclosure = false

    private var sideColor: Color {
        order.side?.lowercased() == "buy" ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
    }

    private var statusColor: Color {
        switch order.status?.lowercased() {
        case "filled":
            AppTheme.ColorToken.positive
        case "canceled", "rejected", "expired", "failed":
            AppTheme.ColorToken.negative
        case "accepted", "new", "pending_new", "partially_filled":
            AppTheme.ColorToken.warning
        default:
            .secondary
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text(order.symbol)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(OrderDisplay.sideText(order.side, locale: locale))
                        .font(AppTypography.badge)
                        .foregroundStyle(sideColor)
                        .lineLimit(1)
                }

                HStack(spacing: 7) {
                    Text(orderDetailText)
                        .font(AppTypography.rowMeta)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if let session = OrderSessionKind.resolve(for: order) {
                        OrderSessionBadgeView(session: session, locale: locale)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 7) {
                Text(OrderDisplay.statusText(order.status, locale: locale))
                    .font(AppTypography.badge)
                    .foregroundStyle(statusColor)
                    .lineLimit(1)

                Text(submittedTimeText)
                    .font(AppTypography.detail.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)

            if showsDisclosure {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, AppTheme.Spacing.rowVertical)
        .accessibilityElement(children: .combine)
    }

    private var orderDetailText: String {
        let size = order.quantity.map { "\(L10n.Orders.quantityPrefix(locale: locale)) \(OrderQuantityFormatter.compactDisplay($0))" }
            ?? order.filledQuantity.flatMap { qty in
                guard let value = NumberParser.decimal(from: qty), value > 0 else { return nil }
                return "\(L10n.Orders.quantityPrefix(locale: locale)) \(OrderQuantityFormatter.compactDisplay(qty))"
            }
            ?? order.notional.map { "\(L10n.Orders.notionalPrefix(locale: locale)) \(AppFormatter.money($0))" }
            ?? AppFormatter.placeholder
        let type = OrderDisplay.orderTypeText(order.type ?? order.orderType, locale: locale)
        return "\(size) · \(type)"
    }

    private var submittedTimeText: String {
        let date = AlpacaDateParser.date(order.filledAt ?? order.submittedAt ?? order.createdAt)
        return AppFormatter.time(date)
    }
}

enum OrderQuantityFormatter {
    /// Rounds a raw share quantity string to a compact, list-friendly decimal string
    /// (0 decimals for whole numbers, <=2 for >=100, <=3 for >=1, <=4 for <1, <=6 for dust).
    static func compactNumeric(_ value: String?) -> String? {
        guard let decimal = NumberParser.decimal(from: value), decimal > 0 else {
            return nil
        }

        var wholeCopy = decimal
        var wholeRounded = Decimal()
        NSDecimalRound(&wholeRounded, &wholeCopy, 0, .down)
        let isWhole = wholeRounded == decimal

        let scale: Int
        if isWhole {
            scale = 0
        } else if decimal >= 100 {
            scale = 2
        } else if decimal >= 1 {
            scale = 3
        } else if decimal >= Decimal(string: "0.0001")! {
            scale = 4
        } else {
            scale = 6
        }

        var copy = decimal
        var rounded = Decimal()
        NSDecimalRound(&rounded, &copy, scale, .plain)
        let text = NumberText.trimTrailingZeros(NSDecimalNumber(decimal: rounded).stringValue)
        return text.isEmpty ? nil : text
    }

    static func compactDisplay(_ value: String?) -> String {
        guard let numeric = compactNumeric(value) else {
            return AppFormatter.placeholder
        }
        return AppFormatter.numberText(numeric)
    }
}

enum OrderSessionKind: Equatable, Sendable {
    case preMarket
    case afterHours
    case overnight
    case extended

    static func resolve(for order: AlpacaOrder) -> OrderSessionKind? {
        guard order.extendedHours == true else {
            return nil
        }

        let isFilled = order.status?.lowercased() == "filled"
        let timestamp = isFilled
            ? (order.filledAt ?? order.submittedAt ?? order.createdAt)
            : (order.submittedAt ?? order.createdAt)

        guard let date = AlpacaDateParser.date(timestamp) else {
            return .extended
        }

        return resolve(at: date, isFilled: isFilled)
    }

    static func resolve(at date: Date, isFilled: Bool) -> OrderSessionKind? {
        let components = easternCalendar.dateComponents([.weekday, .hour, .minute], from: date)
        let weekday = components.weekday ?? 2 // 1 = Sunday, 7 = Saturday
        let minutes = (components.hour ?? 0) * 60 + (components.minute ?? 0)

        // Saturday, Sunday before 20:00 ET, or Friday after 20:00 ET
        if weekday == 7 || (weekday == 1 && minutes < 20 * 60) || (weekday == 6 && minutes >= 20 * 60) {
            return .overnight
        }

        switch minutes {
        case 4 * 60 ..< 9 * 60 + 30:
            return .preMarket
        case 9 * 60 + 30 ..< 16 * 60:
            return isFilled ? nil : .extended
        case 16 * 60 ..< 20 * 60:
            return .afterHours
        default:
            return .overnight
        }
    }

    var systemImage: String {
        switch self {
        case .preMarket:
            AppIcon.Market.preMarket
        case .afterHours:
            AppIcon.Market.afterHours
        case .overnight:
            AppIcon.Market.overnight
        case .extended:
            "clock"
        }
    }

    var tint: Color {
        switch self {
        case .preMarket:
            AppTheme.ColorToken.warning
        case .afterHours:
            Color.orange
        case .overnight:
            Color.indigo
        case .extended:
            AppTheme.ColorToken.warning
        }
    }

    func title(locale: Locale) -> String {
        switch self {
        case .preMarket:
            L10n.string("markets.pre_market", locale: locale)
        case .afterHours:
            L10n.string("markets.after_hours", locale: locale)
        case .overnight:
            L10n.string("markets.overnight", locale: locale)
        case .extended:
            L10n.Orders.extendedHoursTag(locale: locale)
        }
    }

    private static let easternCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        return calendar
    }()
}

struct OrderSessionBadgeView: View {
    let session: OrderSessionKind
    let locale: Locale

    var body: some View {
        Text(session.title(locale: locale))
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(height: 18)
            .background(Color(.tertiarySystemFill), in: Capsule())
            .fixedSize()
    }
}
