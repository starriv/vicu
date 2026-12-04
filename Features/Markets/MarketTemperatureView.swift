import Charts
import SwiftUI

/// The market temperature on the Markets tab: the 0 to 100 reading of risk
/// appetite, its level and the server's short read on what is behind it.
/// Opens the full breakdown. Monochrome throughout: a temperature is not a
/// gain or a loss.
struct MarketTemperatureCard: View {
    let temperature: CloudMarketTemperature
    let onOpenDetail: () -> Void

    var body: some View {
        Button(action: onOpenDetail) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Label {
                        Text(L10n.Markets.temperatureTitle)
                            .font(.caption.weight(.semibold))
                    } icon: {
                        Image(systemName: "thermometer.medium")
                            .font(.caption.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(AppTheme.ColorToken.brandText)

                    Spacer(minLength: 8)

                    // The whole card opens the breakdown, where the session
                    // and update time are shown; the chevron says so.
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }

                MarketTemperatureReadout(temperature: temperature)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                AppTheme.ColorToken.groupedSurface,
                in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(L10n.Markets.temperatureOpenHint))
    }
}

/// The score, its level, the change from the previous close, the scale and
/// the reading. Shared by the card and the detail screen.
private struct MarketTemperatureReadout: View {
    @Environment(\.locale) private var locale

    let temperature: CloudMarketTemperature

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    scoreLabel
                    levelLabel
                    Spacer(minLength: 8)
                    previousLabel
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        scoreLabel
                        levelLabel
                    }
                    previousLabel
                }
            }

            MarketTemperatureScale(score: temperature.score)

            let reading = temperature.localizedReading(locale: locale)
            if !reading.isEmpty {
                Text(reading)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var scoreLabel: some View {
        Text(temperature.score, format: .number)
            .font(.system(.largeTitle, design: .rounded).weight(.semibold).monospacedDigit())
            .foregroundStyle(.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .contentTransition(.numericText())
            .accessibilityLabel(Text(L10n.format("markets.temperature.score_a11y_format", locale: locale, temperature.score)))
    }

    private var levelLabel: some View {
        Text(temperature.level.title)
            .font(.headline)
            .foregroundStyle(.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
    }

    @ViewBuilder
    private var previousLabel: some View {
        if let previous = temperature.previousScore {
            Text(L10n.format("markets.temperature.previous_format", locale: locale, previous))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
    }
}

/// A 0 to 100 bar. The value is spoken by whoever shows the number next to it.
private struct MarketTemperatureScale: View {
    let score: Int
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            let fraction = CGFloat(min(max(score, 0), 100)) / 100
            let fillWidth = proxy.size.width > 0
                ? min(proxy.size.width, max(height, proxy.size.width * fraction))
                : 0
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color(.tertiarySystemFill))
                Capsule()
                    .fill(Color.primary)
                    .frame(width: fillWidth)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// The full temperature: the reading, each dimension with the figure behind
/// its score, and the daily history. Pushed from the card on the Markets tab;
/// reads from the app model so a recomputed temperature shows up in place.
struct MarketTemperatureDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    private var temperature: CloudMarketTemperature? { app.cloudMarketTemperature }

    var body: some View {
        ScrollView {
            if let temperature {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.section) {
                    VStack(alignment: .leading, spacing: 10) {
                        MarketTemperatureReadout(temperature: temperature)
                        ThemeBriefMetaLine(slot: temperature.slot, generatedAt: temperature.generatedAt)
                    }

                    if !temperature.components.isEmpty {
                        section(L10n.Markets.temperatureSectionDimensions) {
                            VStack(spacing: 0) {
                                ForEach(Array(temperature.components.enumerated()), id: \.element.id) { index, component in
                                    if index > 0 {
                                        Divider()
                                            .padding(.leading, 16)
                                            .opacity(0.6)
                                    }
                                    componentRow(component)
                                }
                            }
                        }
                    }

                    // A line needs a few sessions to say anything.
                    let historySeries = MarketTemperatureHistoryChart.resolvedSeries(from: temperature.history)
                    if historySeries.count >= 5 {
                        section(L10n.Markets.temperatureSectionHistory) {
                            MarketTemperatureHistoryChart(series: historySeries)
                                .padding(16)
                        }
                    }

                    Text(L10n.Markets.temperatureScaleNote)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                .padding(.top, AppTheme.Spacing.pageTop)
                .padding(.bottom, AppTheme.Spacing.pageBottom)
            } else {
                ContentUnavailableView {
                    Label(L10n.Markets.temperatureUnavailable, systemImage: "thermometer.medium")
                } description: {
                    EmptyView()
                } actions: {
                    if app.canLoadInvestmentThemes {
                        Button(L10n.Markets.retry) {
                            Task {
                                await app.fetchCloudMarketTemperature(forceRefresh: true)
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 280)
            }
        }
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .navigationTitle(L10n.Markets.temperatureTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .refreshable {
            await app.fetchCloudMarketTemperature(forceRefresh: true)
        }
        .task {
            // The Markets tab stops polling while this screen covers it.
            while !Task.isCancelled {
                await app.fetchCloudMarketTemperature()
                let delay = AppModel.nextMarketIntelPollDelay(since: app.cloudMarketTemperatureUpdatedAt)
                do {
                    try await Task.sleep(for: .seconds(delay))
                } catch {
                    return
                }
            }
        }
    }

    private func section(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.group) {
            AppSectionHeader(title)
                .accessibilityAddTraits(.isHeader)

            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    AppTheme.ColorToken.groupedSurface,
                    in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
                )
        }
    }

    private func componentRow(_ component: MarketTemperatureComponent) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(component.kind.title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)

                Spacer(minLength: 8)

                Text(component.score, format: .number)
                    .font(.callout.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
            }

            MarketTemperatureScale(score: component.score, height: 4)

            if let figure = component.figure(locale: locale) {
                Text(figure)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Closing temperature per trading day. Not interactive, so it never
/// competes with the scroll view or the back swipe.
struct MarketTemperatureHistoryChart: View {
    @Environment(\.locale) private var locale

    let series: [(date: Date, score: Int)]

    /// Parses a trading calendar date (`YYYY-MM-DD`) at noon in the given time
    /// zone so axis formatting in that time zone always lands on the same day.
    nonisolated static func parseTradingDay(
        _ dateISO: String,
        timeZone: TimeZone = .autoupdatingCurrent
    ) -> Date? {
        let parts = dateISO.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else {
            return nil
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = timeZone
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        guard let date = calendar.date(from: components) else { return nil }
        let roundTrip = calendar.dateComponents([.year, .month, .day], from: date)
        guard roundTrip.year == year, roundTrip.month == month, roundTrip.day == day else {
            return nil
        }
        return date
    }

    nonisolated static func resolvedSeries(
        from points: [MarketTemperaturePoint],
        timeZone: TimeZone = .autoupdatingCurrent
    ) -> [(date: Date, score: Int)] {
        var byDate: [Date: Int] = [:]
        for point in points {
            guard let date = parseTradingDay(point.dateISO, timeZone: timeZone) else { continue }
            byDate[date] = min(max(point.score, 0), 100)
        }
        return byDate
            .map { (date: $0.key, score: $0.value) }
            .sorted { $0.date < $1.date }
    }

    var body: some View {
        Chart {
            ForEach(series, id: \.date) { point in
                LineMark(x: .value("Date", point.date), y: .value("Temperature", point.score))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(Color.primary)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
            }
            if let last = series.last {
                PointMark(x: .value("Date", last.date), y: .value("Temperature", last.score))
                    .foregroundStyle(Color.primary)
                    .symbolSize(30)
            }
        }
        .chartYScale(domain: 0...100)
        .chartYAxis {
            AxisMarks(position: .trailing, values: [0, 20, 40, 60, 80, 100]) { _ in
                AxisGridLine().foregroundStyle(Color(.separator).opacity(0.5))
                AxisValueLabel().font(.caption2.monospacedDigit())
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                AxisValueLabel(format: .dateTime.month(.abbreviated).day().locale(locale))
                    .font(.caption2.monospacedDigit())
            }
        }
        .frame(height: 160)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(L10n.Markets.temperatureSectionHistory))
        .accessibilityValue(Text(series.last.map {
            L10n.format("markets.temperature.score_a11y_format", locale: locale, $0.score)
        } ?? ""))
    }
}

// MARK: - Wording

private extension MarketTemperatureLevel {
    var title: LocalizedStringKey {
        switch self {
        case .freezing: L10n.Markets.temperatureLevelFreezing
        case .cold: L10n.Markets.temperatureLevelCold
        case .mild: L10n.Markets.temperatureLevelMild
        case .warm: L10n.Markets.temperatureLevelWarm
        case .hot: L10n.Markets.temperatureLevelHot
        }
    }
}

private extension MarketTemperatureKind {
    var title: LocalizedStringKey {
        switch self {
        case .fear: L10n.Markets.temperatureKindFear
        case .trend: L10n.Markets.temperatureKindTrend
        case .breadth: L10n.Markets.temperatureKindBreadth
        case .flow: L10n.Markets.temperatureKindFlow
        case .options: L10n.Markets.temperatureKindOptions
        case .haven: L10n.Markets.temperatureKindHaven
        }
    }
}

extension MarketTemperatureComponent {
    /// The figure behind the score, in words. Nil when the server sent none.
    func figure(locale: Locale) -> String? {
        guard let rawValue = value, rawValue.isFinite else { return nil }
        let rounded2 = abs(rawValue) < 0.005 ? 0 : rawValue
        let rounded1 = abs(rawValue) < 0.05 ? 0 : rawValue
        let plain = rounded2.formatted(.number.precision(.fractionLength(2)).locale(locale))
        let signed = rounded2.formatted(.number.precision(.fractionLength(2)).sign(strategy: .always()).locale(locale))
        switch kind {
        case .fear:
            return usesRealizedVolatility
                ? L10n.format("markets.temperature.value_realized_vol_format", locale: locale, plain + "%")
                : L10n.format("markets.temperature.value_vix_format", locale: locale, plain)
        case .trend:
            return L10n.format("markets.temperature.value_trend_format", locale: locale, signed + "%")
        case .breadth:
            let share = rounded1.formatted(.number.precision(.fractionLength(1)).locale(locale))
            return L10n.format("markets.temperature.value_breadth_format", locale: locale, share + "%")
        case .flow:
            return L10n.format("markets.temperature.value_flow_format", locale: locale, signed + "%")
        case .options:
            return L10n.format("markets.temperature.value_options_format", locale: locale, plain)
        case .haven:
            return L10n.format("markets.temperature.value_haven_format", locale: locale, signed)
        }
    }
}
