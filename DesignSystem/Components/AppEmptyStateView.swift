import SwiftUI

/// Where an empty state sits, which decides its container (Apple HIG: the empty state
/// replaces the missing content in place and matches that content's container).
enum AppEmptyStateStyle {
    /// Replaces a grouped card (e.g. a Home section); keeps the card surface.
    case card
    /// Replaces a whole screen or list area; no container, sits on the page background.
    case page
    /// Compact row inside an existing card or list.
    case inline
}

enum AppEmptyStateMetrics {
    static let cardMinHeight: CGFloat = 320
}

/// App-wide empty / unavailable state built on the system `ContentUnavailableView`.
///
/// Always give a `message` that says why the content is missing and what to do next, and pass
/// actions as plain `Button`s (they get the system bordered style here).
struct AppEmptyStateView<Action: View>: View {
    let title: LocalizedStringKey
    let message: LocalizedStringKey?
    let systemImage: String
    var style: AppEmptyStateStyle = .card
    var minHeight: CGFloat = AppEmptyStateMetrics.cardMinHeight
    @ViewBuilder let action: Action

    init(
        title: LocalizedStringKey,
        message: LocalizedStringKey? = nil,
        systemImage: String,
        style: AppEmptyStateStyle = .card,
        minHeight: CGFloat = AppEmptyStateMetrics.cardMinHeight,
        @ViewBuilder action: () -> Action
    ) {
        self.title = title
        self.message = message
        self.systemImage = systemImage
        self.style = style
        self.minHeight = minHeight
        self.action = action()
    }

    var body: some View {
        switch style {
        case .card:
            unavailableView
                .frame(maxWidth: .infinity, minHeight: minHeight)
                .background(
                    AppTheme.ColorToken.groupedSurface,
                    in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
                )
        case .page:
            unavailableView
                .frame(maxWidth: .infinity, minHeight: minHeight)
        case .inline:
            inlineView
        }
    }

    private var unavailableView: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            if let message {
                Text(message)
            }
        } actions: {
            action
                .buttonStyle(.bordered)
        }
    }

    /// `ContentUnavailableView` is sized for whole regions; inside a populated card a
    /// compact, left-aligned row reads as part of the list instead.
    private var inlineView: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: systemImage)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)

                if let message {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                action
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .padding(.top, 4)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

extension AppEmptyStateView where Action == EmptyView {
    init(
        title: LocalizedStringKey,
        message: LocalizedStringKey? = nil,
        systemImage: String,
        style: AppEmptyStateStyle = .card,
        minHeight: CGFloat = AppEmptyStateMetrics.cardMinHeight
    ) {
        self.init(
            title: title,
            message: message,
            systemImage: systemImage,
            style: style,
            minHeight: minHeight
        ) {
            EmptyView()
        }
    }
}

/// Label for an empty-state action. Wrap it in a plain `Button` (no custom button style);
/// `AppEmptyStateView` applies the system bordered style.
struct AppEmptyStateActionButton: View {
    let title: LocalizedStringKey
    let systemImage: String?

    init(_ title: LocalizedStringKey, systemImage: String? = nil) {
        self.title = title
        self.systemImage = systemImage
    }

    var body: some View {
        // Inside a List row the system may collapse a Label to its icon and stretch the
        // bordered capsule vertically; pin the title and the label's natural size.
        Group {
            if let systemImage {
                Label(title, systemImage: systemImage)
                    .labelStyle(.titleAndIcon)
            } else {
                Text(title)
            }
        }
        .lineLimit(1)
        .fixedSize()
    }
}
