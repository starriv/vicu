import SwiftUI

struct BrokerBrand: Sendable, Equatable {
    let imageName: String
    let roundsCorners: Bool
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
