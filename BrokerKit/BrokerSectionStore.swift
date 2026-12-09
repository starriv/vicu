import Observation
import SwiftUI

/// One broker section's data. It fails on its own: the core sections around it are unaffected.
@MainActor
@Observable
final class BrokerSectionStore<Value: Sendable> {
    private(set) var value: Value?
    /// Loading failed and there is nothing to show.
    private(set) var failed = false
    @ObservationIgnored private let fetch: @Sendable () async throws -> Value
    /// The load in flight; a second caller waits for it instead of sending another request.
    @ObservationIgnored private var inFlight: Task<Error?, Never>?
    @ObservationIgnored private var isCancelledBySession = false
    @ObservationIgnored private var loadToken = 0

    init(fetch: @escaping @Sendable () async throws -> Value) {
        self.fetch = fetch
    }

    func cancel() {
        isCancelledBySession = true
        loadToken += 1
        inFlight?.cancel()
        inFlight = nil
    }

    func loadIfNeeded() async {
        guard value == nil, !failed else { return }
        await load()
    }

    /// Keeps the last value when a refresh fails, and returns that error so the screen can report it.
    @discardableResult
    func load() async -> Error? {
        if let inFlight {
            return await inFlight.value
        }
        isCancelledBySession = false
        loadToken += 1
        let token = loadToken
        let task = Task { await performLoad(token: token) }
        inFlight = task
        let error = await task.value
        if loadToken == token {
            inFlight = nil
        }
        return error
    }

    func retry() async {
        failed = false
        await load()
    }

    private func performLoad(token: Int) async -> Error? {
        do {
            let loaded = try await fetch()
            guard !isCancelledBySession, loadToken == token else { return nil }
            value = loaded
            failed = false
            return nil
        } catch where error.isRequestCancellation {
            if !isCancelledBySession, loadToken == token, value == nil {
                failed = true
            }
            return nil
        } catch {
            guard !isCancelledBySession, loadToken == token else { return nil }
            if value == nil {
                failed = true
                return nil
            }
            return error
        }
    }
}

/// Shows a broker section from its store: the real rows redacted while the first load runs,
/// an error row with Retry when it fails, the rows once loaded.
struct BrokerSectionContent<Value: Sendable, Content: View>: View {
    let store: BrokerSectionStore<Value>
    let placeholder: Value
    /// Header of the section that holds the error row.
    let header: String
    let failureTitle: String
    var retryTitle: LocalizedStringKey = L10n.Common.retry
    @ViewBuilder let content: (Value) -> Content

    var body: some View {
        if let value = store.value {
            content(value)
        } else if store.failed {
            Section(header) {
                BrokerSectionErrorRow(title: failureTitle, retryTitle: retryTitle) {
                    Task { await store.retry() }
                }
            }
        } else {
            content(placeholder)
                .redacted(reason: .placeholder)
                .allowsHitTesting(false)
        }
    }
}

private struct BrokerSectionErrorRow: View {
    let title: String
    let retryTitle: LocalizedStringKey
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Text(title)
                .font(AppTypography.rowTitle)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
            Button(retryTitle, action: retry)
                .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }
}

/// A title and a value, the row every account section uses. Built on `LabeledContent`, so it
/// stacks the value under the title at large accessibility sizes. The optional symbol stays
/// secondary gray: colored badges are kept for rows that navigate somewhere.
struct BrokerValueRow: View {
    let title: Text
    let value: String
    var tint: Color = .secondary
    var systemImage: String?

    init(title: String, value: String, tint: Color = .secondary, systemImage: String? = nil) {
        self.title = Text(verbatim: title)
        self.value = value
        self.tint = tint
        self.systemImage = systemImage
    }

    init(_ title: LocalizedStringKey, value: String, tint: Color = .secondary, systemImage: String? = nil) {
        self.title = Text(title)
        self.value = value
        self.tint = tint
        self.systemImage = systemImage
    }

    var body: some View {
        LabeledContent {
            Text(value)
                .font(AppTypography.rowMeta.monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
        } label: {
            if let systemImage {
                Label {
                    titleText
                } icon: {
                    Image(systemName: systemImage)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            } else {
                titleText
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var titleText: some View {
        title
            .font(AppTypography.rowTitle)
            .foregroundStyle(.primary)
            .lineLimit(1)
    }
}
