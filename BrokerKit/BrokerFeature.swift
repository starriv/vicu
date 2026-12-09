import Foundation

/// Something a broker may or may not offer. Shared screens ask whether a feature is enabled instead of
/// checking which broker is active; each broker module declares the features it supports.
struct BrokerFeature: Hashable, Sendable {
    let id: String

    init(_ id: String) {
        self.id = id
    }
}

// MARK: - Core variances

/// Core features that brokers support to different degrees.
extension BrokerFeature {
    /// An intraday (1D) equity curve; without it the portfolio chart starts at 1W.
    static let intradayPortfolioHistory = BrokerFeature("core.intraday_portfolio_history")
    /// Watchlists kept on `vicu-server`; without it they stay on this device, scoped to the account.
    static let remoteWatchlists = BrokerFeature("core.remote_watchlists")
    /// A hint to retry from the broker's dashboard when OAuth sign-in fails.
    static let oauthDashboardRetryHint = BrokerFeature("core.oauth_dashboard_retry_hint")

    // Not served by `vicu-server` for any broker yet. No module declares them, so their screens stay hidden.
    static let accountActivities = BrokerFeature("core.account_activities")
    static let marketNews = BrokerFeature("core.market_news")
    static let optionCharts = BrokerFeature("core.option_charts")
    static let bracketOrders = BrokerFeature("core.bracket_orders")
}
