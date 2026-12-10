import SwiftUI

struct RecentOrdersSummaryView: View {
    @Environment(AppModel.self) private var app
    var showsInitialSkeleton = false

    private var recentOrders: [AlpacaOrder] {
        Array(app.portfolio.orders.prefix(3))
    }

    var body: some View {
        let orders = recentOrders

        if showsInitialSkeleton {
            HomeRecentOrdersSummarySkeleton()
        } else {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.group) {
                NavigationLink {
                    OrdersView()
                } label: {
                    AppSectionHeader(L10n.Orders.recentTitle) {
                        HStack(spacing: 6) {
                            if !orders.isEmpty {
                                Text("\(orders.count)")
                                    .font(AppTypography.detail.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }

                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if orders.isEmpty {
                    NavigationLink {
                        OrdersView()
                    } label: {
                        AppEmptyStateView(
                            title: L10n.Orders.recentEmptyTitle,
                            message: L10n.Orders.recentEmptyDescription,
                            systemImage: AppIcon.More.orders,
                            minHeight: 150
                        )
                    }
                    .buttonStyle(.plain)
                } else {
                    orderList(orders)
                }
            }
        }
    }

    private func orderList(_ orders: [AlpacaOrder]) -> some View {
        OrderSummaryListCard(orders: orders)
            .environment(\.closingCombinationIDs, app.portfolio.closingCombinationIDs)
    }
}

#Preview {
    NavigationStack {
        RecentOrdersSummaryView()
            .environment(AppModel())
    }
}
