import SwiftUI

struct MarketAICopilotSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme

    let overview: MarketOverview?
    let themes: [InvestmentTheme]
    let focusedTheme: InvestmentThemeDetail?
    let exposures: [PortfolioThemeExposure]
    let pulse: MarketPulseSnapshot
    let initialPrompt: String?
    let onSelectDestination: (MarketCopilotActionDestination) -> Void

    @State private var messages: [MarketCopilotMessage] = []
    @State private var draftQuery = ""
    @State private var isThinking = false
    @State private var hasSubmittedInitialPrompt = false
    /// Themes whose brief was already waited for once; later questions do not wait again.
    @State private var briefWaitedSlugs: Set<String> = []
    @FocusState private var isInputFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                contextBanner

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            if messages.isEmpty {
                                emptyStatePrompts
                            } else {
                                ForEach(messages) { message in
                                    MarketCopilotBubble(
                                        message: message,
                                        onTapDestination: onSelectDestination
                                    )
                                    .id(message.id)
                                }

                                if isThinking {
                                    HStack(spacing: 8) {
                                        ProgressView()
                                            .controlSize(.small)
                                        Text(L10n.HomeAI.copilotAnalyzing)
                                            .font(AppTypography.detail)
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .background(AppTheme.ColorToken.groupedSurface, in: Capsule())
                                    .id("market-copilot-thinking")
                                }
                            }
                        }
                        .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                        .padding(.vertical, 16)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: messages.count) { _, _ in
                        if let lastID = messages.last?.id {
                            withAnimation(.snappy) {
                                proxy.scrollTo(lastID, anchor: .bottom)
                            }
                        }
                    }
                }

                composerBar
            }
            .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
            .navigationTitle(L10n.Markets.copilotTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    AppSheetCloseButton()
                }
            }
            .task {
                guard !hasSubmittedInitialPrompt else { return }
                hasSubmittedInitialPrompt = true
                if let initialPrompt, !initialPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    await submit(query: initialPrompt)
                }
            }
        }
    }

    private var contextBanner: some View {
        HStack(spacing: 8) {
            if let focusedTheme {
                Text(focusedTheme.theme.localizedName(locale: app.preferredLocale))
                    .font(AppTypography.detail.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if let quote = app.resolvedThemeQuote(for: focusedTheme.theme.slug, fallback: focusedTheme.theme.quote) {
                    Text(verbatim: "·")
                        .foregroundStyle(.tertiary)
                    Text(AppFormatter.signedPercent(quote.changeFraction))
                        .font(AppTypography.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(quote.isPositive ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative)
                }
            } else if let qqq = overview?.indexQuotes.first(where: { $0.symbol == "QQQ" }) ?? overview?.indexQuotes.first {
                Text(verbatim: qqq.symbol)
                    .font(AppTypography.detail.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(AppFormatter.signedPercent(qqq.percentChange))
                    .font(AppTypography.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(qqq.isPositive ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative)
                Text(verbatim: "·")
                    .foregroundStyle(.tertiary)
                Text(pulse.breadthSummary)
                    .font(AppTypography.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Text(pulse.breadthSummary)
                    .font(AppTypography.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            if let dateISO = focusedTheme?.theme.quote?.sessionDateISO
                ?? themes.compactMap({ $0.quote?.sessionDateISO }).first {
                Text(verbatim: dateISO)
                    .font(AppTypography.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
        .padding(.vertical, 10)
        .background(AppTheme.ColorToken.groupedSurface)
        .overlay(alignment: .bottom) {
            Divider().opacity(0.5)
        }
    }

    private var emptyStatePrompts: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.Markets.copilotWelcomeTitle)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)

                Text(L10n.Markets.copilotWelcomeSubtitle)
                    .font(AppTypography.detail)
                    .foregroundStyle(.secondary)
                    .lineSpacing(AppTypography.secondaryLineSpacing)
            }
            .padding(.top, 4)

            VStack(spacing: 10) {
                ForEach(suggestedPrompts, id: \.self) { prompt in
                    Button {
                        Task {
                            await submit(query: prompt)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: AppIcon.Intelligence.copilot)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(colorScheme == .dark ? AppTheme.ColorToken.brand : AppTheme.ColorToken.brandText)
                                .frame(width: 24)

                            Text(prompt)
                                .font(AppTypography.detail.weight(.medium))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)

                            Spacer(minLength: 8)

                            Image(systemName: "arrow.up.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(
                            AppTheme.ColorToken.groupedSurface,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var suggestedPrompts: [String] {
        if let focusedTheme {
            let name = focusedTheme.theme.localizedName(locale: app.preferredLocale)
            let locale = app.preferredLocale
            return [
                L10n.format("markets.intel.prompt_theme_breakdown", locale: locale, name),
                L10n.format("markets.intel.prompt_theme_latest", locale: locale, name),
                L10n.string("markets.intel.prompt_portfolio_overlap", locale: locale)
            ]
        }
        return pulse.suggestedPrompts
    }

    private var composerBar: some View {
        HStack(spacing: 10) {
            TextField(L10n.Markets.copilotPlaceholder, text: $draftQuery, axis: .vertical)
                .font(AppTypography.rowTitle)
                .lineLimit(1...3)
                .focused($isInputFocused)
                .submitLabel(.send)
                .onSubmit {
                    submitCurrentDraft()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(AppTheme.ColorToken.groupedSurface, in: Capsule())

            Button {
                submitCurrentDraft()
            } label: {
                Image(systemName: AppIcon.Intelligence.send)
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(canSend ? AppTheme.ColorToken.brandText : Color(.tertiaryLabel))
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .accessibilityLabel(L10n.Common.submit)
        }
        .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
        .padding(.vertical, 10)
        .background(AppTheme.ColorToken.pageBackground)
        .overlay(alignment: .top) {
            Divider().opacity(0.4)
        }
    }

    private var canSend: Bool {
        !draftQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isThinking
    }

    private func submitCurrentDraft() {
        let trimmed = draftQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isThinking else { return }
        draftQuery = ""
        isInputFocused = false
        Task {
            await submit(query: trimmed)
        }
    }

    private func submit(query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        messages.append(MarketCopilotMessage(role: .user, text: trimmed))
        isThinking = true
        defer { isThinking = false }

        let intelligence = app.services.marketIntelligence
        if let theme = intelligence.matchedTheme(in: trimmed, themes: themes, focusedTheme: focusedTheme) {
            await loadThemeBrief(slug: theme.slug)
        }

        let reply = await intelligence.respond(
            to: trimmed,
            overview: overview,
            themes: themes,
            focusedTheme: focusedTheme,
            exposures: exposures,
            themeBriefs: app.cloudThemeBriefsBySlug,
            locale: app.preferredLocale
        )
        messages.append(reply)
    }
}

private extension MarketAICopilotSheet {
    /// Gets the server's news-grounded brief for a theme the user asked about. The server
    /// writes a missing brief in the background, so wait briefly for it before answering.
    func loadThemeBrief(slug: String) async {
        let maxAttempts = briefWaitedSlugs.contains(slug) ? 1 : 4
        briefWaitedSlugs.insert(slug)
        for attempt in 0..<maxAttempts {
            if await app.fetchCloudThemeBrief(slug: slug, forceRefresh: true) != nil {
                return
            }
            guard attempt < maxAttempts - 1 else { return }
            do {
                try await Task.sleep(for: .seconds(4))
            } catch {
                return
            }
        }
    }
}

private struct MarketCopilotBubble: View {
    let message: MarketCopilotMessage
    let onTapDestination: (MarketCopilotActionDestination) -> Void

    var body: some View {
        VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 8) {
            if message.role == .user {
                HStack {
                    Spacer(minLength: 48)
                    Text(message.text)
                        .font(AppTypography.detail.weight(.medium))
                        .foregroundStyle(Color(.systemBackground))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(
                            Color.primary,
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                        )
                }
            } else {
                Text(message.text)
                    .font(AppTypography.detail)
                    .foregroundStyle(.primary)
                    .lineSpacing(4)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        AppTheme.ColorToken.groupedSurface,
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                    )

                if !message.actions.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(message.actions) { action in
                                Button {
                                    onTapDestination(action.destination)
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(action.title)
                                            .font(.caption.weight(.semibold))
                                        Image(systemName: "chevron.right")
                                            .font(.caption2.weight(.bold))
                                    }
                                    .foregroundStyle(AppTheme.ColorToken.brandText)
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 32)
                                    .background(
                                        AppTheme.ColorToken.brand.opacity(0.12),
                                        in: Capsule()
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .scrollClipDisabled()
                }
            }
        }
    }
}
