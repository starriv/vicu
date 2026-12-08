import SwiftUI
import UIKit

/// Visual direction for theme share percentage values after display-precision rounding.
enum ThemeShareMoveDirection: Equatable {
    case positive
    case neutral
    case negative
}

/// One cell of the share card's heatmap: a member with its session change, or
/// the trailing cell that stands for the members left out.
struct ThemeShareTile: Identifiable, Equatable {
    let label: String
    /// Session change in percent units; nil for the cell that counts the members left out.
    let changePercent: Double?

    var id: String { label }
}

/// A fixed snapshot of a theme for the share card. Built once when the sheet
/// opens: live quote frames must never re-render the poster.
struct ThemeSharePayload: Identifiable {
    struct Brief: Equatable {
        let headline: String
        let analysis: String?
        let slot: ThemeBriefSlot?
    }

    static let maximumTileCount = 24
    static let compactMaximumTileCount = 18
    /// Smallest heatmap weight, as a share of the largest move, so a quiet member still fits its symbol.
    static let minimumWeightShare = 0.25

    let id = UUID()
    let capturedAt: Date
    private let theme: InvestmentTheme
    let themeName: String
    let quote: ThemeQuoteSummary?
    let heat: ThemeHeat?
    private let cloudBrief: CloudThemeBrief?
    let brief: Brief?
    let tiles: [ThemeShareTile]

    init(
        theme: InvestmentTheme,
        quote: ThemeQuoteSummary?,
        members: [ThemeMember],
        cloudBrief: CloudThemeBrief?,
        locale: Locale,
        capturedAt: Date = .now
    ) {
        self.capturedAt = capturedAt
        self.theme = theme.withQuote(nil)
        themeName = theme.localizedName(locale: locale)
        self.quote = quote
        heat = theme.heat
        self.cloudBrief = cloudBrief
        let resolvedBrief = Self.brief(from: cloudBrief, quoteSessionDateISO: quote?.sessionDateISO, locale: locale)
        brief = resolvedBrief
        let tileLimit = resolvedBrief == nil ? Self.maximumTileCount : Self.compactMaximumTileCount
        tiles = Self.tiles(members: members, limit: tileLimit)
    }

    func themeName(locale: Locale) -> String {
        theme.localizedName(locale: locale)
    }

    func brief(locale: Locale) -> Brief? {
        Self.brief(from: cloudBrief, quoteSessionDateISO: quote?.sessionDateISO, locale: locale)
    }

    /// Rounds to 2 decimal places of percent and collapses `-0.00` to `0` so sign, text, and color always agree.
    static func normalizedPercent(_ changePercent: Double) -> Double {
        guard changePercent.isFinite else {
            return 0
        }

        let rounded = (changePercent * 100).rounded() / 100
        return rounded == 0 ? 0 : rounded
    }

    static func direction(for changePercent: Double?) -> ThemeShareMoveDirection {
        guard let changePercent else {
            return .neutral
        }

        let normalized = normalizedPercent(changePercent)
        if normalized > 0 {
            return .positive
        }
        if normalized < 0 {
            return .negative
        }
        return .neutral
    }

    static func formattedPercent(_ changePercent: Double?) -> String {
        guard let changePercent else {
            return AppFormatter.placeholder
        }

        let normalized = normalizedPercent(changePercent)
        guard normalized != 0 else {
            return AppFormatter.percent(0)
        }

        return AppFormatter.signedPercent(normalized / 100)
    }

    /// The server brief, only when it was written for the exact same session the quotes belong to:
    /// a poster must not pair one day's move with another day's explanation, or guess when either date is missing.
    static func brief(
        from cloudBrief: CloudThemeBrief?,
        quoteSessionDateISO: String?,
        locale: Locale
    ) -> Brief? {
        guard let cloudBrief,
              let briefDate = cloudBrief.sessionDateISO?.trimmingCharacters(in: .whitespacesAndNewlines),
              let quoteDate = quoteSessionDateISO?.trimmingCharacters(in: .whitespacesAndNewlines),
              !briefDate.isEmpty,
              briefDate == quoteDate else {
            return nil
        }

        let snapshot = cloudBrief.toBriefSnapshot(locale: locale)
        guard !snapshot.headline.isEmpty else {
            return nil
        }

        return Brief(headline: snapshot.headline, analysis: snapshot.analysis, slot: snapshot.slot)
    }

    /// Priced members, largest move first. Past `limit`, the smallest moves fold into one `+N` cell.
    static func tiles(members: [ThemeMember], limit: Int) -> [ThemeShareTile] {
        let quoted = members
            .compactMap { member -> ThemeShareTile? in
                guard let quote = member.quote, quote.changePercent.isFinite else {
                    return nil
                }
                return ThemeShareTile(label: member.symbol, changePercent: quote.changePercent)
            }
            .sorted { lhs, rhs in
                let lhsMove = abs(lhs.changePercent ?? 0)
                let rhsMove = abs(rhs.changePercent ?? 0)
                if lhsMove == rhsMove {
                    return lhs.label < rhs.label
                }
                return lhsMove > rhsMove
            }

        let cap = max(limit, 2)
        guard quoted.count > cap else {
            return quoted
        }

        let visible = Array(quoted.prefix(cap - 1))
        return visible + [ThemeShareTile(label: "+\(quoted.count - visible.count)", changePercent: nil)]
    }

    /// Largest absolute move among the member cells, in percent units.
    static func largestMove(in tiles: [ThemeShareTile]) -> Double {
        tiles.compactMap(\.changePercent).filter(\.isFinite).map(abs).max() ?? 0
    }

    /// Heatmap areas: the absolute move, floored so every cell keeps room for its label.
    static func weights(for tiles: [ThemeShareTile]) -> [Double] {
        let largest = largestMove(in: tiles)
        guard largest > 0 else {
            return tiles.map { _ in 1 }
        }

        let floor = largest * minimumWeightShare
        return tiles.map { tile in
            let move = tile.changePercent.flatMap { $0.isFinite ? abs($0) : nil } ?? 0
            return max(move, floor)
        }
    }

    /// The quotes' trading date (America/New_York), not the phone's local date.
    static func sessionDateText(iso: String?, locale: Locale, now: Date = .now) -> String {
        let newYork = TimeZone(identifier: "America/New_York") ?? .gmt
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = newYork

        var style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        style.timeZone = newYork
        style.calendar = calendar
        style.locale = locale

        guard let iso else {
            return now.formatted(style)
        }

        let parts = iso.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0].count == 4,
              parts[1].count == 2,
              parts[2].count == 2,
              parts.allSatisfy({ part in part.allSatisfy { $0.isASCII && $0.isNumber } }),
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else {
            return now.formatted(style)
        }

        let components = DateComponents(year: year, month: month, day: day, hour: 12)
        guard components.isValidDate(in: calendar),
              let date = calendar.date(from: components) else {
            return now.formatted(style)
        }

        return date.formatted(style)
    }
}

struct ThemeShareSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.locale) private var locale
    let payload: ThemeSharePayload

    var body: some View {
        SharePosterSheet(
            title: L10n.ThemeShare.title,
            previewAccessibility: L10n.ThemeShare.previewAccessibility,
            sharePreviewTitle: L10n.ThemeShare.sharePreviewTitle(name: payload.themeName(locale: locale), locale: locale),
            aspectRatio: 3.0 / 4.0,
            renderTriggerID: "\(payload.id)-\(locale.identifier)-\(colorScheme)",
            render: {
                Self.makeRenderedImage(payload: payload, locale: locale, colorScheme: colorScheme)
            }
        )
    }

    @MainActor
    static func makeRenderedImage(
        payload: ThemeSharePayload,
        locale: Locale,
        colorScheme: ColorScheme
    ) -> AssetRenderedShareImage? {
        let content = ThemeShareCard(payload: payload, locale: locale)
            .frame(width: 600, height: 800)
            .environment(\.colorScheme, colorScheme)
            .environment(\.locale, locale)

        let renderer = ImageRenderer(content: content)
        renderer.proposedSize = ProposedViewSize(width: 600, height: 800)
        renderer.scale = 2.0
        return renderer.uiImage.flatMap(AssetRenderedShareImage.init(image:))
    }
}

private struct ThemeShareCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let payload: ThemeSharePayload
    let locale: Locale

    private var style: ShareCardStyle {
        ShareCardStyle(colorScheme: colorScheme)
    }

    private func tint(for direction: ThemeShareMoveDirection, neutralTint: Color) -> Color {
        switch direction {
        case .positive: AppTheme.ColorToken.positive
        case .negative: AppTheme.ColorToken.negative
        case .neutral: neutralTint
        }
    }

    private var changeTint: Color {
        tint(for: ThemeSharePayload.direction(for: payload.quote?.changePercent), neutralTint: style.secondaryText)
    }

    var body: some View {
        ZStack {
            ShareCardBackground(accentTint: changeTint, style: style)

            VStack(alignment: .leading, spacing: 0) {
                Text(payload.themeName(locale: locale))
                    .font(.system(size: 32, weight: .black, design: .rounded))
                    .foregroundStyle(style.primaryText)
                    .lineLimit(2)
                    .minimumScaleFactor(0.65)
                    .fixedSize(horizontal: false, vertical: true)

                Text(ThemeSharePayload.formattedPercent(payload.quote?.changePercent))
                    .font(.system(size: 68, weight: .black, design: .rounded))
                    .monospacedDigit()
                    .tracking(-1.5)
                    .foregroundStyle(changeTint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                    .padding(.top, 10)

                if let quote = payload.quote {
                    breadth(quote)
                        .padding(.top, 12)
                }

                if let heat = payload.heat {
                    heatStrip(heat)
                        .padding(.top, 16)
                }

                if let brief = payload.brief(locale: locale) {
                    briefCard(brief)
                        .padding(.top, 14)
                }

                if payload.tiles.isEmpty {
                    Spacer(minLength: 14)
                } else {
                    Text(L10n.ThemeShare.heatmapTitle(locale: locale))
                        .font(.system(size: 17, weight: .black, design: .rounded))
                        .foregroundStyle(style.primaryText)
                        .lineLimit(1)
                        .padding(.top, 18)

                    ThemeShareHeatmap(tiles: payload.tiles, colorScheme: colorScheme)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .padding(.top, 10)
                        .padding(.bottom, 16)
                }

                ShareCardFooter(
                    timestampText: ThemeSharePayload.sessionDateText(
                        iso: payload.quote?.sessionDateISO,
                        locale: locale,
                        now: payload.capturedAt
                    ),
                    style: style
                )
            }
            .padding(36)
        }
    }

    private func breadth(_ quote: ThemeQuoteSummary) -> some View {
        VStack(spacing: 7) {
            ThemeShareBreadthBar(quote: quote, neutral: style.tertiaryText.opacity(0.45))
                .frame(height: 8)

            HStack {
                Text(L10n.ThemeShare.advancers(count: quote.advancers, locale: locale))
                    .foregroundStyle(AppTheme.ColorToken.positive)

                Spacer(minLength: 8)

                Text(L10n.ThemeShare.decliners(count: quote.decliners, locale: locale))
                    .foregroundStyle(AppTheme.ColorToken.negative)
            }
            .font(.system(size: 13, weight: .bold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
        }
    }

    private func heatStrip(_ heat: ThemeHeat) -> some View {
        HStack(spacing: 0) {
            ShareCardMetricColumn(
                title: L10n.string("markets.themes.heat.rank_label", locale: locale),
                value: L10n.format("markets.themes.heat.rank_format", locale: locale, heat.rank),
                valueTint: style.primaryText,
                style: style
            )

            metricDivider

            ShareCardMetricColumn(
                title: L10n.string("markets.themes.heat.change_5d", locale: locale),
                value: ThemeSharePayload.formattedPercent(heat.change5DPercent),
                valueTint: tint(for: ThemeSharePayload.direction(for: heat.change5DPercent), neutralTint: style.primaryText),
                style: style
            )

            metricDivider

            ShareCardMetricColumn(
                title: L10n.string("markets.themes.heat.change_20d", locale: locale),
                value: ThemeSharePayload.formattedPercent(heat.change20DPercent),
                valueTint: tint(for: ThemeSharePayload.direction(for: heat.change20DPercent), neutralTint: style.primaryText),
                style: style
            )
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(style.metricBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(style.metricBorder, lineWidth: 1)
        }
    }

    private var metricDivider: some View {
        Rectangle()
            .fill(style.divider)
            .frame(width: 1)
            .padding(.vertical, 12)
    }

    private func briefCard(_ brief: ThemeSharePayload.Brief) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: AppIcon.Intelligence.copilot)
                    .font(.system(size: 11, weight: .bold))

                Text(briefLabel(slot: brief.slot))
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .lineLimit(1)
            }
            .foregroundStyle(style.metricTitleText)

            Text(brief.headline)
                .font(.system(size: 18, weight: .heavy, design: .rounded))
                .foregroundStyle(style.primaryText)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)

            if let analysis = brief.analysis {
                Text(analysis)
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(style.secondaryText)
                    .lineSpacing(3)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 5)
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(style.metricBackground, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(style.metricBorder, lineWidth: 1)
        }
    }

    private func briefLabel(slot: ThemeBriefSlot?) -> String {
        let title = L10n.string("markets.theme.brief_title", locale: locale)
        guard let slot else {
            return title
        }

        let slotKey = switch slot {
        case .preMarket: "markets.theme.brief_slot_pre_market"
        case .intraday: "markets.theme.brief_slot_intraday"
        case .postMarket: "markets.theme.brief_slot_post_market"
        }
        return "\(title) · \(L10n.string(slotKey, locale: locale))"
    }
}

private struct ThemeShareBreadthBar: View {
    let quote: ThemeQuoteSummary
    let neutral: Color

    private var segments: [(count: Int, color: Color)] {
        [
            (quote.advancers, AppTheme.ColorToken.positive),
            (quote.unchanged, neutral),
            (quote.decliners, AppTheme.ColorToken.negative)
        ].filter { $0.count > 0 }
    }

    var body: some View {
        GeometryReader { proxy in
            let segments = segments
            let spacing: CGFloat = 4
            let total = CGFloat(segments.reduce(0) { $0 + $1.count })
            let usable = max(proxy.size.width - spacing * CGFloat(max(segments.count - 1, 0)), 0)

            if segments.isEmpty {
                Capsule().fill(neutral)
            } else {
                HStack(spacing: spacing) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                        Capsule()
                            .fill(segment.color)
                            .frame(width: usable * CGFloat(segment.count) / total)
                    }
                }
            }
        }
    }
}

/// Seamless squarified treemap: area and shade both follow the session move.
private struct ThemeShareHeatmap: View {
    private static let baseFontSize: CGFloat = 24
    private static let changeFontScale: CGFloat = 0.8
    private static let minimumTwoLineFontSize: CGFloat = 9.5
    private static let maximumSymbolOnlyFontSize: CGFloat = 14
    private static let minimumSymbolOnlyFontSize: CGFloat = 9

    let tiles: [ThemeShareTile]
    let colorScheme: ColorScheme

    var body: some View {
        Canvas { context, size in
            let rects = SquarifiedTreemapLayout.rects(
                weights: ThemeSharePayload.weights(for: tiles),
                in: size
            )
            let largestMove = ThemeSharePayload.largestMove(in: tiles)
            let palette = ThemeShareHeatPalette(colorScheme: colorScheme)

            for (tile, rect) in zip(tiles, rects) where rect.width > 0 && rect.height > 0 {
                // A hairline of overlap hides antialiasing seams between neighbours.
                context.fill(
                    Path(rect.insetBy(dx: -0.25, dy: -0.25)),
                    with: .color(palette.fill(changePercent: tile.changePercent, largestMove: largestMove))
                )
                drawLabel(for: tile, in: rect, context: &context)
            }
        }
    }

    private func drawLabel(for tile: ThemeShareTile, in rect: CGRect, context: inout GraphicsContext) {
        let unbounded = CGSize(width: CGFloat.infinity, height: CGFloat.infinity)
        let available = CGSize(width: rect.width - 8, height: rect.height - 8)
        guard available.width > 0, available.height > 0 else {
            return
        }

        let symbolSize = context.resolve(symbolText(tile.label, size: Self.baseFontSize)).measure(in: unbounded)
        guard symbolSize.width > 0, symbolSize.height > 0 else {
            return
        }

        let changeLabel = tile.changePercent.map { ThemeSharePayload.formattedPercent($0) }

        if let changeLabel {
            let changeSize = context
                .resolve(changeText(changeLabel, size: Self.baseFontSize * Self.changeFontScale))
                .measure(in: unbounded)
            let baseWidth = max(symbolSize.width, changeSize.width)
            let baseHeight = symbolSize.height + changeSize.height
            if baseWidth > 0, baseHeight > 0 {
                let scale = min(1, available.width / baseWidth, available.height / baseHeight)
                if drawTwoLineIfReadable(
                    symbol: tile.label,
                    change: changeLabel,
                    initialFontSize: Self.baseFontSize * scale,
                    available: available,
                    rect: rect,
                    context: &context
                ) {
                    return
                }
            }
        }

        // Too small for two lines: the symbol alone, or nothing when even that would be unreadable.
        let scale = min(1, available.width / symbolSize.width, available.height / symbolSize.height)
        let cap = changeLabel == nil ? Self.baseFontSize : Self.maximumSymbolOnlyFontSize
        var fontSize = min(Self.baseFontSize * scale, cap)
        guard fontSize >= Self.minimumSymbolOnlyFontSize else {
            return
        }

        var resolved = context.resolve(symbolText(tile.label, size: fontSize))
        var measured = resolved.measure(in: unbounded)
        if measured.width > available.width || measured.height > available.height,
           measured.width > 0,
           measured.height > 0 {
            let fix = min(available.width / measured.width, available.height / measured.height) * 0.98
            fontSize *= fix
            guard fontSize >= Self.minimumSymbolOnlyFontSize else {
                return
            }
            resolved = context.resolve(symbolText(tile.label, size: fontSize))
            measured = resolved.measure(in: unbounded)
            guard measured.width <= available.width + 0.5, measured.height <= available.height + 0.5 else {
                return
            }
        }

        context.drawLayer { layer in
            layer.clip(to: Path(rect.insetBy(dx: 2, dy: 2)))
            layer.draw(resolved, at: CGPoint(x: rect.midX, y: rect.midY), anchor: .center)
        }
    }

    private func drawTwoLineIfReadable(
        symbol: String,
        change: String,
        initialFontSize: CGFloat,
        available: CGSize,
        rect: CGRect,
        context: inout GraphicsContext
    ) -> Bool {
        var fontSize = initialFontSize
        guard fontSize >= Self.minimumTwoLineFontSize else {
            return false
        }

        let unbounded = CGSize(width: CGFloat.infinity, height: CGFloat.infinity)
        var resolvedSymbol = context.resolve(symbolText(symbol, size: fontSize))
        var resolvedChange = context.resolve(changeText(change, size: fontSize * Self.changeFontScale))
        var symbolSize = resolvedSymbol.measure(in: unbounded)
        var changeSize = resolvedChange.measure(in: unbounded)

        let measuredWidth = max(symbolSize.width, changeSize.width)
        let measuredHeight = symbolSize.height + changeSize.height
        if measuredWidth > available.width || measuredHeight > available.height,
           measuredWidth > 0,
           measuredHeight > 0 {
            let fix = min(available.width / measuredWidth, available.height / measuredHeight) * 0.98
            fontSize *= fix
            guard fontSize >= Self.minimumTwoLineFontSize else {
                return false
            }

            resolvedSymbol = context.resolve(symbolText(symbol, size: fontSize))
            resolvedChange = context.resolve(changeText(change, size: fontSize * Self.changeFontScale))
            symbolSize = resolvedSymbol.measure(in: unbounded)
            changeSize = resolvedChange.measure(in: unbounded)
        }

        guard max(symbolSize.width, changeSize.width) <= available.width + 0.5,
              (symbolSize.height + changeSize.height) <= available.height + 0.5 else {
            return false
        }

        let top = rect.midY - (symbolSize.height + changeSize.height) / 2
        context.drawLayer { layer in
            layer.clip(to: Path(rect.insetBy(dx: 2, dy: 2)))
            layer.draw(
                resolvedSymbol,
                at: CGPoint(x: rect.midX, y: top + symbolSize.height / 2),
                anchor: .center
            )
            layer.draw(
                resolvedChange,
                at: CGPoint(x: rect.midX, y: top + symbolSize.height + changeSize.height / 2),
                anchor: .center
            )
        }
        return true
    }

    private func symbolText(_ label: String, size: CGFloat) -> Text {
        Text(verbatim: label)
            .font(.system(size: size, weight: .black, design: .rounded))
            .foregroundStyle(ThemeShareHeatPalette.label)
    }

    private func changeText(_ label: String, size: CGFloat) -> Text {
        Text(verbatim: label)
            .font(.system(size: size, weight: .bold, design: .rounded).monospacedDigit())
            .foregroundStyle(ThemeShareHeatPalette.label)
    }
}

/// Heatmap fills: one hue per direction, deepening with the size of the move.
/// Every shade meets WCAG AA (>= 4.5:1) against the white label.
struct ThemeShareHeatPalette {
    struct RGB: Equatable {
        let red: Double
        let green: Double
        let blue: Double

        func mixed(with other: RGB, amount: Double) -> RGB {
            RGB(
                red: red + (other.red - red) * amount,
                green: green + (other.green - green) * amount,
                blue: blue + (other.blue - blue) * amount
            )
        }

        var color: Color {
            Color(red: red / 255, green: green / 255, blue: blue / 255)
        }

        var contrastAgainstWhite: Double {
            func linearize(_ channel: Double) -> Double {
                let srgb = channel / 255.0
                return srgb <= 0.03928 ? srgb / 12.92 : pow((srgb + 0.055) / 1.055, 2.4)
            }
            let luminance = 0.2126 * linearize(red) + 0.7152 * linearize(green) + 0.0722 * linearize(blue)
            return 1.05 / (luminance + 0.05)
        }
    }

    static let label = Color.white

    private static let strongUp = RGB(red: 15, green: 132, blue: 57)
    private static let strongDown = RGB(red: 217, green: 48, blue: 37)

    private let faintUp: RGB
    private let faintDown: RGB
    private let flat: RGB
    private let overflow: RGB

    init(colorScheme: ColorScheme) {
        switch colorScheme {
        case .dark:
            faintUp = RGB(red: 47, green: 90, blue: 67)
            faintDown = RGB(red: 110, green: 58, blue: 55)
            flat = RGB(red: 70, green: 73, blue: 79)
            overflow = RGB(red: 70, green: 73, blue: 79)
        default:
            faintUp = RGB(red: 64, green: 126, blue: 90)
            faintDown = RGB(red: 168, green: 86, blue: 80)
            flat = RGB(red: 108, green: 113, blue: 121)
            overflow = RGB(red: 108, green: 113, blue: 121)
        }
    }

    func rgb(changePercent: Double?, largestMove: Double) -> RGB {
        guard let changePercent else {
            return overflow
        }

        let normalized = ThemeSharePayload.normalizedPercent(changePercent)
        guard normalized != 0 else {
            return flat
        }

        let intensity = largestMove > 0 ? min(abs(changePercent) / largestMove, 1) : 0
        return normalized > 0
            ? faintUp.mixed(with: Self.strongUp, amount: intensity)
            : faintDown.mixed(with: Self.strongDown, amount: intensity)
    }

    func fill(changePercent: Double?, largestMove: Double) -> Color {
        rgb(changePercent: changePercent, largestMove: largestMove).color
    }
}
