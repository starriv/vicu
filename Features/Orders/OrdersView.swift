import SwiftUI
import UIKit

struct OrdersView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale
    @State private var filterState = OrdersFilterCriteria()
    @State private var filterResult = OrdersFilterResult()
    @State private var filterPipeline = OrdersFilterPipeline()
    @State private var presentedSheet: OrdersSheet?
    @State private var pendingCancellationOrder: AlpacaOrder?
    @State private var actionOrderIDs = Set<String>()
    @State private var appliedRequestIDs = Set<UUID>()
    @State private var transientRequestCriteria: OrdersFilterCriteria?

    private let initialRequest: OrdersListRequest?

    init(initialRequest: OrdersListRequest? = nil) {
        self.initialRequest = initialRequest
        _filterState = State(initialValue: initialRequest?.criteria ?? OrdersFilterCriteria())
    }

    private var displayedOrders: [AlpacaOrder] {
        filterResult.orders
    }

    private var ordersFingerprint: String {
        app.portfolio.orders
            .map { "\($0.id)|\($0.summary)|\($0.createdAt ?? "")|\($0.submittedAt ?? "")|\($0.filledAt ?? "")" }
            .joined(separator: "\n")
    }

    var body: some View {
        BasicLayout(L10n.Orders.title, style: .scroll(spacing: 14)) {
            content
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Picker(L10n.Orders.filterSide(locale: locale), selection: $filterState.side) {
                        ForEach(OrderSideFilter.allCases) { side in
                            Text(side.title(locale: locale)).tag(side)
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .foregroundStyle(sideToolbarTint)
                }
                .accessibilityLabel(L10n.Orders.filterSide(locale: locale))

                OrdersFilterButton(criteria: filterState) {
                    presentedSheet = .filters
                }
            }
        }
        .refreshable {
            await app.refresh()
        }
        .sheet(item: $presentedSheet, onDismiss: handleSheetDismissed) { sheet in
            switch sheet {
            case .filters:
                OrdersFilterSheet(
                    criteria: $filterState,
                    orders: app.portfolio.orders,
                    availableSymbols: filterResult.availableSymbols
                )
            case .replacePrice(let draft):
                OrderPriceReplacementSheet(draft: draft)
            case .cancelOrder(let draft):
                OrderCancellationConfirmationSheet(draft: draft) {
                    await cancel(draft.order)
                }
            }
        }
        .task {
            bindFilterPipelineIfNeeded()
            applyOrdersListRequest(initialRequest)
            applyOrdersListRequest(app.pendingOrdersListRequest, consumesAppRequest: true)
        }
        .task(id: app.pendingCancellationOrderID) {
            await presentPendingCancellationIfNeeded()
        }
        .onChange(of: filterState) { _, newValue in
            reconcileTransientFilterTracking(with: newValue)
            filterPipeline.accept(newValue)
        }
        .onChange(of: ordersFingerprint) { _, _ in
            filterPipeline.acceptOrders(app.portfolio.orders)
        }
        .onChange(of: app.pendingOrdersListRequest) { _, request in
            applyOrdersListRequest(request, consumesAppRequest: true)
        }
        .onChange(of: app.selectedTab) { _, selectedTab in
            guard selectedTab != .orders else {
                return
            }

            clearTransientFilterIfNeeded()
        }
    }

    @ViewBuilder
    private var content: some View {
        if app.portfolio.orders.isEmpty {
            emptyState(systemImage: AppIcon.More.orders)
        } else {
            OrdersQuickStatusControl(
                selection: $filterState.status,
                locale: locale
            )

            if hasExtraActiveFilters {
                OrdersActiveFiltersStrip(
                    criteria: $filterState,
                    locale: locale
                )
            }

            if displayedOrders.isEmpty {
                AppEmptyStateView(
                    title: filterState.isDefault ? L10n.Orders.emptyTitle : L10n.Orders.filteredEmptyTitle,
                    message: filterState.isDefault ? L10n.Orders.emptyDescription : L10n.Orders.filteredEmptyDescription,
                    systemImage: "line.3.horizontal.decrease.circle",
                    style: .page
                ) {
                    if !filterState.isDefault {
                        Button {
                            withAnimation(.snappy) {
                                filterState = OrdersFilterCriteria()
                            }
                        } label: {
                            AppEmptyStateActionButton(
                                LocalizedStringKey(L10n.Orders.filterReset(locale: locale)),
                                systemImage: "arrow.counterclockwise"
                            )
                        }
                    }
                }
                .padding(.top, 20)
            } else {
                OrderActionList(
                    orders: displayedOrders,
                    onCancelRequested: { order in
                        presentCancellationSheet(for: order)
                    },
                    onReplacePrice: { order, field in
                        presentedSheet = .replacePrice(OrderPriceReplacementDraft(order: order, field: field))
                    }
                )
            }
        }
    }

    private var hasExtraActiveFilters: Bool {
        filterState.side != .all
            || filterState.timeRange != .lastWeek
            || !filterState.symbols.isEmpty
            || filterState.status == .other
    }

    private var sideToolbarTint: Color {
        switch filterState.side {
        case .all:
            .primary
        case .buy:
            AppTheme.ColorToken.positive
        case .sell:
            AppTheme.ColorToken.negative
        }
    }

    @discardableResult
    private func cancel(_ order: AlpacaOrder) async -> Bool {
        guard !actionOrderIDs.contains(order.id) else {
            pendingCancellationOrder = nil
            return false
        }

        pendingCancellationOrder = nil
        actionOrderIDs.insert(order.id)
        defer { actionOrderIDs.remove(order.id) }

        do {
            try await app.cancelOrder(order)
            toastCenter.show(L10n.Orders.cancelRequestedToast(symbol: order.symbol, locale: locale))
            return true
        } catch {
            toastCenter.showError(error, locale: locale)
            return false
        }
    }

    private func presentCancellationSheet(for order: AlpacaOrder) {
        pendingCancellationOrder = order
        presentedSheet = .cancelOrder(OrderCancellationDraft(order: order))
    }

    private func handleSheetDismissed() {
        pendingCancellationOrder = nil
    }

    /// A Live Activity can arm the cancel confirmation from the Lock Screen
    /// (`vicu://order/<id>?action=cancel`). The order list is the only place that
    /// owns that sheet, so it resolves the request once the order is available.
    private func presentPendingCancellationIfNeeded() async {
        guard let orderID = app.pendingCancellationOrderID else {
            return
        }

        if let order = app.portfolio.orders.first(where: { $0.id == orderID }) {
            app.pendingCancellationOrderID = nil
            presentCancellationSheet(for: order)
            return
        }

        await app.refresh()

        guard app.pendingCancellationOrderID == orderID else {
            return
        }

        if let order = app.portfolio.orders.first(where: { $0.id == orderID }) {
            app.pendingCancellationOrderID = nil
            presentCancellationSheet(for: order)
        } else {
            app.pendingCancellationOrderID = nil
        }
    }

    private func emptyState(systemImage: String) -> some View {
        AppEmptyStateView(
            title: L10n.Orders.emptyTitle,
            message: L10n.Orders.emptyDescription,
            systemImage: systemImage,
            style: .page
        )
    }

    private func bindFilterPipelineIfNeeded() {
        filterPipeline.bind { result in
            filterResult = result
        }
        filterPipeline.acceptOrders(app.portfolio.orders)
        filterPipeline.accept(filterState)
    }

    private func applyOrdersListRequest(
        _ request: OrdersListRequest?,
        consumesAppRequest: Bool = false
    ) {
        guard let request, !appliedRequestIDs.contains(request.id) else {
            return
        }

        appliedRequestIDs.insert(request.id)
        transientRequestCriteria = request.criteria.normalized()
        filterState = request.criteria
        filterPipeline.accept(request.criteria)

        if consumesAppRequest {
            app.consumeOrdersListRequest(request)
        }
    }

    private func reconcileTransientFilterTracking(with criteria: OrdersFilterCriteria) {
        guard let transientRequestCriteria else {
            return
        }

        if criteria.normalized() != transientRequestCriteria {
            self.transientRequestCriteria = nil
        }
    }

    private func clearTransientFilterIfNeeded() {
        guard let transientRequestCriteria else {
            return
        }

        self.transientRequestCriteria = nil
        guard filterState.normalized() == transientRequestCriteria else {
            return
        }

        let defaultCriteria = OrdersFilterCriteria()
        filterState = defaultCriteria
        filterPipeline.accept(defaultCriteria)
    }
}

private enum OrdersSheet: Identifiable {
    case filters
    case replacePrice(OrderPriceReplacementDraft)
    case cancelOrder(OrderCancellationDraft)

    var id: String {
        switch self {
        case .filters:
            "filters"
        case .replacePrice(let draft):
            draft.id
        case .cancelOrder(let draft):
            draft.id
        }
    }
}

struct OrderCancellationDraft: Identifiable {
    let order: AlpacaOrder

    var id: String { "cancel-\(order.id)" }
}

struct OrderCancellationConfirmationSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    let draft: OrderCancellationDraft
    let onConfirm: () async -> Bool

    @State private var isSubmitting = false

    private var order: AlpacaOrder { draft.order }

    var body: some View {
        AppActionSheetContainer(
            title: L10n.Orders.cancelSheetTitle(locale: locale),
            isSubmitting: isSubmitting,
            minHeight: 380,
            maxHeight: 660,
            fallbackHeight: 290 + CGFloat(detailItems.count) * 46
        ) {
            VStack(spacing: 0) {
                OrderCancellationHeroHeader(order: order)
                    .padding(.top, 6)
                    .padding(.bottom, 22)

                AppSheetInfoCard(items: detailItems)

                AppSheetActionButton(
                    title: L10n.Orders.cancelOrder(locale: locale),
                    submittingTitle: L10n.Orders.cancelHoldSubmitting(locale: locale),
                    tint: AppTheme.ColorToken.negative,
                    isSubmitting: isSubmitting
                ) {
                    await submit()
                }
                .padding(.top, 20)
                .padding(.bottom, 4)
            }
        }
    }

    private var detailItems: [AppSheetInfoItem] {
        var items: [AppSheetInfoItem] = []

        if let limitPrice = OrderDisplay.moneyIfPresent(order.limitPrice) {
            items.append(AppSheetInfoItem(
                title: L10n.Orders.Detail.limitPrice,
                value: limitPrice
            ))
        }

        if let stopPrice = OrderDisplay.moneyIfPresent(order.stopPrice) {
            items.append(AppSheetInfoItem(
                title: L10n.Orders.Detail.stopPrice,
                value: stopPrice
            ))
        }

        if let filled = NumberParser.decimal(from: order.filledQuantity), filled > 0 {
            items.append(AppSheetInfoItem(
                title: L10n.Orders.Detail.filledQuantity,
                value: AppFormatter.numberText(order.filledQuantity)
            ))
        }

        if OrderDisplay.clean(order.timeInForce) != nil {
            items.append(AppSheetInfoItem(
                title: L10n.Orders.Detail.timeInForce,
                value: OrderDisplay.timeInForceText(order.timeInForce, locale: locale)
            ))
        }

        if order.extendedHours == true {
            items.append(AppSheetInfoItem(
                title: L10n.Orders.Detail.extendedHours,
                value: OrderDisplay.sessionText(extendedHours: true, locale: locale)
            ))
        }

        items.append(AppSheetInfoItem(
            title: L10n.Orders.Detail.createdAt,
            value: OrderDisplay.dateTime(order.createdAt, locale: locale)
        ))

        return items
    }

    private func submit() async {
        guard !isSubmitting else {
            return
        }

        isSubmitting = true
        let succeeded = await onConfirm()
        isSubmitting = false

        if succeeded {
            dismiss()
        }
    }
}

private struct OrderCancellationHeroHeader: View {
    @Environment(\.locale) private var locale

    let order: AlpacaOrder

    var body: some View {
        VStack(alignment: .center, spacing: 0) {
            HStack(spacing: 6) {
                AppSheetBadgePill(
                    title: sideOrderBadgeText,
                    tint: OrderDisplay.sideTint(order.side)
                )

                AppSheetBadgePill(
                    title: OrderDisplay.statusText(order.status, locale: locale),
                    tint: OrderDisplay.statusTint(order.status),
                    horizontalPadding: 10,
                    backgroundOpacity: 0.14
                )
            }

            Text(heroPrimaryText)
                .font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.58)
                .padding(.top, 14)

            if let heroSubtitleText {
                Text(heroSubtitleText)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary.opacity(0.78))
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
                    .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var sideOrderBadgeText: String {
        let side = OrderDisplay.sideText(order.side, locale: locale)
        let type = OrderDisplay.orderTypeText(order.type ?? order.orderType, locale: locale)
        return "\(side) · \(type)"
    }

    private var hasNotional: Bool {
        NumberParser.decimal(from: order.notional) != nil
    }

    private var hasQuantity: Bool {
        NumberParser.decimal(from: order.quantity) != nil
    }

    private var heroPrimaryText: String {
        if hasNotional {
            return AppFormatter.money(order.notional)
        }
        if hasQuantity, order.symbol.count <= 10 {
            return "\(AppFormatter.numberText(order.quantity)) \(order.symbol)"
        }
        return order.symbol
    }

    private var heroSubtitleText: String? {
        if hasNotional {
            return order.symbol
        }
        if hasQuantity, order.symbol.count > 10 {
            return "\(L10n.Orders.quantityPrefix(locale: locale)) \(AppFormatter.numberText(order.quantity))"
        }
        return nil
    }
}

struct OrderPriceReplacementDraft: Identifiable {
    let order: AlpacaOrder
    let field: AlpacaOrderPriceField

    var id: String { "\(order.id)-\(field.rawValue)" }

    var initialPriceText: String {
        NumberText.trimTrailingZeros(field.currentValue(in: order) ?? "")
    }
}

struct OrderPriceReplacementSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    let draft: OrderPriceReplacementDraft
    var onReplaced: ((AlpacaOrder) -> Void)? = nil
    @State private var priceText: String
    @State private var isSubmitting = false
    @FocusState private var isFocused: Bool

    init(draft: OrderPriceReplacementDraft, onReplaced: ((AlpacaOrder) -> Void)? = nil) {
        self.draft = draft
        self.onReplaced = onReplaced
        _priceText = State(initialValue: draft.initialPriceText)
    }

    private var order: AlpacaOrder { draft.order }

    var body: some View {
        AppActionSheetContainer(
            title: L10n.Orders.replacePriceTitle,
            isSubmitting: isSubmitting,
            minHeight: 380,
            maxHeight: 560,
            fallbackHeight: 410,
            allowsLargeDetent: true
        ) {
            VStack(spacing: 0) {
                heroHeader
                    .padding(.top, 6)
                    .padding(.bottom, 22)

                priceInputCard

                AppSheetActionButton(
                    title: L10n.Orders.savePrice(locale: locale),
                    submittingTitle: L10n.Trade.simpleSubmitting(locale: locale),
                    tint: AppTheme.ColorToken.actionPrimary,
                    isEnabled: canSubmit,
                    isSubmitting: isSubmitting
                ) {
                    await submit()
                }
                .padding(.top, 20)
                .padding(.bottom, 4)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(L10n.Trade.optionDone(locale: locale)) {
                    isFocused = false
                }
                .font(.subheadline.weight(.semibold))
            }
        }
        .task {
            isFocused = true
        }
    }

    private var heroHeader: some View {
        VStack(alignment: .center, spacing: 0) {
            AppSheetBadgePill(
                title: sideOrderBadgeText,
                tint: OrderDisplay.sideTint(order.side)
            )

            Text(order.symbol)
                .font(.system(size: 36, weight: .bold, design: .rounded))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.58)
                .padding(.top, 12)

            HStack(spacing: 6) {
                Text(L10n.Orders.currentPrice)
                    .foregroundStyle(.secondary)

                Text(AppFormatter.money(draft.field.currentValue(in: order)))
                    .foregroundStyle(.primary.opacity(0.82))
            }
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .lineLimit(1)
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
    }

    private var priceInputCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(draft.field.title(locale: locale))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)

                Spacer()

                if !priceText.isEmpty {
                    Button {
                        priceText = ""
                        isFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.Common.clear)
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: "$")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)

                TextField("0.00", text: $priceText)
                    .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.primary)
                    .keyboardType(.decimalPad)
                    .focused($isFocused)
                    .onChange(of: priceText) { _, value in
                        let normalized = Self.normalizedDecimalInput(value)
                        if normalized != value {
                            priceText = normalized
                        }
                    }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .appSheetCard(horizontalPadding: 18, verticalPadding: 16)
    }

    private var sideOrderBadgeText: String {
        let side = OrderDisplay.sideText(order.side, locale: locale)
        let type = OrderDisplay.orderTypeText(order.type ?? order.orderType, locale: locale)
        return "\(side) · \(type)"
    }

    private var canSubmit: Bool {
        guard let decimal = NumberParser.decimal(from: NumberText.trimTrailingZeros(priceText)) else {
            return false
        }

        return decimal > 0 && NumberText.trimTrailingZeros(priceText) != draft.initialPriceText
    }

    private func submit() async {
        guard canSubmit, !isSubmitting else {
            return
        }

        isSubmitting = true
        defer { isSubmitting = false }

        do {
            let replaced = try await app.replaceOrderPrice(draft.order, field: draft.field, priceText: priceText)
            toastCenter.show(L10n.Orders.priceReplacedToast(symbol: draft.order.symbol, locale: locale))
            onReplaced?(replaced)
            dismiss()
        } catch {
            toastCenter.showError(error, locale: locale)
        }
    }

    private static func normalizedDecimalInput(_ value: String) -> String {
        var result = ""
        var hasDecimalSeparator = false

        for character in value {
            if let scalar = character.unicodeScalars.first, scalar.value >= 48, scalar.value <= 57 {
                result.append(character)
            } else if (character == "." || character == ","), !hasDecimalSeparator {
                hasDecimalSeparator = true
                result.append(".")
            }
        }

        guard !result.isEmpty else {
            return ""
        }

        if let separatorIndex = result.firstIndex(of: ".") {
            let integerPart = normalizedInteger(String(result[..<separatorIndex]))
            let fractionPart = String(result[result.index(after: separatorIndex)...].prefix(4))
            return "\(integerPart).\(fractionPart)"
        }

        return normalizedInteger(result)
    }

    private static func normalizedInteger(_ value: String) -> String {
        let trimmed = value.drop { $0 == "0" }
        return trimmed.isEmpty ? "0" : String(trimmed)
    }
}

private struct OrdersQuickStatusControl: View {
    @Binding var selection: OrderStatusFilter
    let locale: Locale

    private let primaryStatuses: [OrderStatusFilter] = [.all, .open, .filled, .canceled]

    var body: some View {
        Picker(L10n.Orders.filterStatus(locale: locale), selection: $selection) {
            ForEach(primaryStatuses) { status in
                Text(status.title(locale: locale))
                    .tag(status)
            }
        }
        .pickerStyle(.segmented)
        .controlSize(.large)
        .sensoryFeedback(.selection, trigger: selection)
    }
}

private struct OrdersActiveFiltersStrip: View {
    @Binding var criteria: OrdersFilterCriteria
    let locale: Locale

    private var sortedSymbols: [String] {
        criteria.symbols.sorted()
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if criteria.status == .other {
                    removablePill(criteria.status.title(locale: locale)) {
                        withAnimation(.snappy) {
                            criteria.status = .all
                        }
                    }
                }

                if criteria.side != .all {
                    removablePill(criteria.side.title(locale: locale)) {
                        withAnimation(.snappy) {
                            criteria.side = .all
                        }
                    }
                }

                if criteria.timeRange != .lastWeek {
                    removablePill(criteria.timeRange.title(locale: locale)) {
                        withAnimation(.snappy) {
                            criteria.timeRange = .lastWeek
                        }
                    }
                }

                ForEach(sortedSymbols, id: \.self) { symbol in
                    removablePill(symbol) {
                        withAnimation(.snappy) {
                            _ = criteria.symbols.remove(symbol)
                        }
                    }
                }

                Button {
                    withAnimation(.snappy) {
                        criteria = OrdersFilterCriteria()
                    }
                } label: {
                    Text(L10n.Orders.filterReset(locale: locale))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .frame(height: 28)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func removablePill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Color(.tertiarySystemFill), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct OrderActionList: View {
    let orders: [AlpacaOrder]
    let onCancelRequested: (AlpacaOrder) -> Void
    let onReplacePrice: (AlpacaOrder, AlpacaOrderPriceField) -> Void
    @State private var selectedOrder: SelectedActionOrder?

    private var hasActionableRow: Bool {
        orders.contains { $0.hasRowActions }
    }

    var body: some View {
        LazyVStack(spacing: 0) {
            let lastID = orders.last?.id
            let reservesActionSlot = hasActionableRow

            ForEach(orders) { order in
                OrderListRow(
                    order: order,
                    siblingOrders: orders,
                    reservesActionSlot: reservesActionSlot,
                    onSelect: {
                        selectedOrder = SelectedActionOrder(order: order)
                    },
                    onCancelRequested: {
                        onCancelRequested(order)
                    },
                    onReplacePrice: { field in
                        onReplacePrice(order, field)
                    }
                )

                if order.id != lastID {
                    AppSheetDivider()
                        .padding(.leading, 66)
                }
            }
        }
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .navigationDestination(item: $selectedOrder) { selectedOrder in
            OrderDetailView(order: selectedOrder.order)
        }
    }
}

private struct OrderListRow: View {
    @Environment(\.locale) private var locale

    let order: AlpacaOrder
    let siblingOrders: [AlpacaOrder]
    let reservesActionSlot: Bool
    let onSelect: () -> Void
    let onCancelRequested: () -> Void
    let onReplacePrice: (AlpacaOrderPriceField) -> Void

    private var isOpenOrder: Bool {
        OrderStatusFilter.open.matches(order)
    }

    private var isCanceledOrder: Bool {
        OrderStatusFilter.canceled.matches(order)
    }

    private var sideTint: Color {
        OrderDisplay.sideTint(order.side)
    }

    private var sessionKind: OrderSessionKind? {
        OrderSessionKind.resolve(for: order)
    }

    private var bracketRole: OrderBracketRole? {
        OrderBracketRole.resolve(for: order, in: siblingOrders)
    }

    private var logoSymbol: String {
        if order.assetClass?.lowercased() == "us_option" || order.symbol.count > 10 {
            let descriptor = OptionContractDescriptor(symbol: order.symbol)
            if !descriptor.underlyingSymbol.isEmpty {
                return descriptor.underlyingSymbol
            }
        }
        return order.symbol
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Button(action: onSelect) {
                HStack(alignment: .center, spacing: 10) {
                    rowSummary

                    if !order.hasRowActions {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .frame(width: reservesActionSlot ? 44 : nil, alignment: .center)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(AppSheetPressButtonStyle())

            if order.hasRowActions {
                OrderRowActionMenu(
                    order: order,
                    onCancelRequested: { _ in onCancelRequested() },
                    onReplacePrice: { _, field in onReplacePrice(field) }
                )
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }

    private var rowSummary: some View {
        HStack(alignment: .center, spacing: 12) {
            SymbolLogoView(
                symbol: logoSymbol,
                size: 38,
                assetClass: order.assetClass,
                assetCategory: PositionAssetCategory(symbol: order.symbol, assetClass: order.assetClass)
            )

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(order.symbol)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.76)

                    Text(OrderDisplay.sideText(order.side, locale: locale))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(sideTint)
                        .lineLimit(1)

                    if let bracketRole {
                        OrderBracketRoleBadgeView(role: bracketRole, locale: locale)
                    }

                    if let sessionKind {
                        OrderSessionBadgeView(session: sessionKind, locale: locale)
                    }

                    Spacer(minLength: 6)

                    Text(primaryValueText)
                        .font(.body.weight(.semibold).monospacedDigit())
                        .foregroundStyle(isCanceledOrder ? .secondary : .primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)
                }

                HStack(alignment: .center, spacing: 8) {
                    Text(secondaryDetailText)
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 6)

                    HStack(spacing: 5) {
                        if isOpenOrder {
                            Circle()
                                .fill(AppTheme.ColorToken.warning)
                                .frame(width: 6, height: 6)
                        }

                        Text(statusAndTimeText)
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(isOpenOrder ? Color.primary.opacity(0.78) : Color.secondary)
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var primaryValueText: String {
        let assetClass = order.assetClass ?? "us_equity"

        if let qty = NumberParser.decimal(from: order.quantity), qty > 0,
           let compactQty = OrderQuantityFormatter.compactNumeric(order.quantity) {
            if let filled = NumberParser.decimal(from: order.filledQuantity),
               filled > 0,
               filled < qty,
               let compactFilled = OrderQuantityFormatter.compactNumeric(order.filledQuantity) {
                let totalWithUnit = PositionDisplay.quantityText(
                    compactQty,
                    assetClass: assetClass,
                    symbol: order.symbol,
                    locale: locale
                )
                return "\(AppFormatter.numberText(compactFilled))/\(totalWithUnit)"
            }

            return PositionDisplay.quantityText(
                compactQty,
                assetClass: assetClass,
                symbol: order.symbol,
                locale: locale
            )
        }

        if let filled = NumberParser.decimal(from: order.filledQuantity),
           filled > 0,
           let compactFilled = OrderQuantityFormatter.compactNumeric(order.filledQuantity) {
            return PositionDisplay.quantityText(
                compactFilled,
                assetClass: assetClass,
                symbol: order.symbol,
                locale: locale
            )
        }

        if let notional = NumberParser.decimal(from: order.notional), notional > 0 {
            return AppFormatter.money(notional)
        }

        return AppFormatter.placeholder
    }

    private var secondaryDetailText: String {
        let typeText = OrderDisplay.orderTypeText(order.type ?? order.orderType, locale: locale)
        let priceText = OrderDisplay.moneyIfPresent(order.filledAveragePrice)
            ?? OrderDisplay.moneyIfPresent(order.limitPrice)
            ?? OrderDisplay.moneyIfPresent(order.stopPrice)

        if let priceText {
            return "\(typeText) · \(priceText)"
        }
        return typeText
    }

    private var statusAndTimeText: String {
        let status = OrderDisplay.statusText(order.status, locale: locale)
        guard let time = orderTimeText else {
            return status
        }
        return "\(status) · \(time)"
    }

    private var orderTimeText: String? {
        guard let date = AlpacaDateParser.date(order.filledAt ?? order.submittedAt ?? order.createdAt) else {
            return nil
        }

        // Match the order detail page, which shows every timestamp in US Eastern time.
        if Self.easternCalendar.isDateInToday(date) {
            return Self.todayTimeFormatter.string(from: date)
        }

        return Self.monthDayTimeFormatter.string(from: date)
    }

    private static let easternCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = OrderDisplay.easternTimeZone
        return calendar
    }()

    private static let todayTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = easternCalendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = OrderDisplay.easternTimeZone
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let monthDayTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = easternCalendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = OrderDisplay.easternTimeZone
        formatter.dateFormat = "MM/dd HH:mm"
        return formatter
    }()
}

private struct OrderRowActionMenu: View {
    @Environment(\.locale) private var locale

    let order: AlpacaOrder
    let onCancelRequested: (AlpacaOrder) -> Void
    let onReplacePrice: (AlpacaOrder, AlpacaOrderPriceField) -> Void

    private var canReplacePrice: Bool {
        order.supportsPriceReplacement && order.editablePriceField != nil
    }

    var body: some View {
        Menu {
            if order.supportsPriceReplacement, let field = order.editablePriceField {
                Button {
                    onReplacePrice(order, field)
                } label: {
                    Label(L10n.Orders.replacePrice(locale: locale), systemImage: "pencil")
                }
            }

            if order.supportsCancellation {
                if canReplacePrice {
                    Divider()
                }

                Button(role: .destructive) {
                    onCancelRequested(order)
                } label: {
                    Label(L10n.Orders.cancelOrder(locale: locale), systemImage: "xmark.circle")
                }
            }
        } label: {
            OrderRowActionMenuLabel(isEnabled: true)
        }
        .accessibilityLabel(L10n.Orders.actionMenu(locale: locale))
    }
}

private struct OrderRowActionMenuLabel: View {
    let isEnabled: Bool

    var body: some View {
        Image(systemName: "ellipsis")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(isEnabled ? Color.secondary : Color(.tertiaryLabel))
            .frame(width: 32, height: 32)
            .background(Color(.tertiarySystemFill).opacity(isEnabled ? 0.9 : 0.45), in: Circle())
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}

private struct SelectedActionOrder: Identifiable, Hashable {
    let order: AlpacaOrder

    var id: String { order.id }

    static func == (lhs: SelectedActionOrder, rhs: SelectedActionOrder) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

private extension AlpacaOrder {
    var hasRowActions: Bool {
        supportsCancellation || supportsPriceReplacement
    }
}

private struct OrdersFilterButton: View {
    @Environment(\.locale) private var locale

    let criteria: OrdersFilterCriteria
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: criteria.activeFilterCount > 0
                    ? "line.3.horizontal.decrease.circle.fill"
                    : "line.3.horizontal.decrease.circle")

                if criteria.activeFilterCount > 0 {
                    Text("\(criteria.activeFilterCount)")
                        .font(.footnote.weight(.semibold).monospacedDigit())
                }
            }
        }
        .accessibilityLabel(L10n.Orders.filterTitle(locale: locale))
        .accessibilityValue(L10n.Orders.filterActiveCount(criteria.activeFilterCount, locale: locale))
    }
}

#Preview {
    NavigationStack {
        OrdersView()
            .environment(AppModel())
    }
}
