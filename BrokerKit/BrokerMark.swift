import SwiftUI

/// How a broker's mark is drawn. Each broker module supplies its own.
struct BrokerBrand: Sendable, Equatable {
    /// Asset catalog name of the mark, with its own light and dark variants; never tinted.
    let imageName: String
    /// Whether the mark is a square icon that needs rounded corners.
    let roundsCorners: Bool
    /// Bundle identifier owning the asset catalog, or `nil` for the main app bundle.
    let bundleIdentifier: String?

    init(imageName: String, roundsCorners: Bool, bundleIdentifier: String? = nil) {
        self.imageName = imageName
        self.roundsCorners = roundsCorners
        self.bundleIdentifier = bundleIdentifier
    }

    var bundle: Bundle? {
        bundleIdentifier.flatMap(Bundle.init(identifier:))
    }
}

/// A broker's own mark, from the files the broker publishes, unaltered.
struct BrokerMark: View {
    static let size: CGFloat = 32

    @Environment(BrokerRuntime.self) private var runtime
    let provider: BrokerProvider
    var size: CGFloat = BrokerMark.size

    var body: some View {
        Color.clear
            .frame(width: size, height: size)
            .overlay {
                if let brand = runtime.catalog.module(for: provider)?.brand {
                    let image = Image(brand.imageName, bundle: brand.bundle)
                        .resizable()
                        .scaledToFit()
                    if brand.roundsCorners {
                        image
                            .clipShape(RoundedRectangle(cornerRadius: size / 4, style: .continuous))
                    } else {
                        image
                    }
                }
            }
            .accessibilityHidden(true)
    }
}
