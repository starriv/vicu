import SwiftUI

enum AppTheme {
    enum ColorToken {
        /// Vicu brand emerald (`#10B981`), matching the ascending bar of the layered App Icon.
        static let brand = Color(red: 0.063, green: 0.725, blue: 0.506)
        /// WCAG-compliant adaptive brand foreground (deep emerald `#059669` in Light Mode, luminous mint `#34D399` in Dark Mode).
        static let brandText = Color.accentColor
        static let brandForeground = Color.white
        static let brandAlt = Color(red: 0.020, green: 0.588, blue: 0.412)
        static let brandDark = Color(red: 0.204, green: 0.827, blue: 0.600)
        /// Solid high-contrast monochrome CTA fill (immune to iOS 26 Liquid Glass sheet vibrancy dimming).
        static let actionPrimary = Color(
            uiColor: UIColor { $0.userInterfaceStyle == .dark ? .white : .black }
        )
        static let actionPrimaryForeground = Color(
            uiColor: UIColor { $0.userInterfaceStyle == .dark ? .black : .white }
        )
        static let positive = Color.green
        static let negative = Color.red
        static let warning = Color.orange
        static let icon = Color(.secondaryLabel)
        static let pageBackground = Color(.systemGroupedBackground)
        static let groupedSurface = Color(.secondarySystemGroupedBackground)
    }

    enum Spacing {
        static let pageHorizontal: CGFloat = 20
        static let pageTop: CGFloat = 12
        static let pageTitleTop: CGFloat = 8
        static let pageTitleBottom: CGFloat = 6
        static let pageBottom: CGFloat = 36
        static let section: CGFloat = 28
        static let group: CGFloat = 12
        static let rowVertical: CGFloat = 14
    }

    enum CornerRadius {
        static let groupedSurface: CGFloat = 18
        static let chip: CGFloat = 20
    }

    enum Shadow {
        static let chipRadius: CGFloat = 10
        static let chipY: CGFloat = 4
        static let chipSelectedOpacity: Double = 0.10
        static let chipDefaultOpacity: Double = 0.05
    }
}
