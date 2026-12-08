import NukeUI
import SwiftUI

struct SymbolLogoView: View {
    let symbol: String
    let size: CGFloat
    var assetClass: String? = nil
    var assetCategory: PositionAssetCategory? = nil
    var assetName: String? = nil
    var exchange: String? = nil
    var isETF: Bool? = nil
    var usesGlass: Bool = false

    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if shouldUseLogoDev {
                LazyImage(url: logoURL) { state in
                    if let image = state.image {
                        logoContainer {
                            image
                                .resizable()
                                .scaledToFill()
                        }
                    } else {
                        generatedBadge
                    }
                }
                .onCompletion { result in
                    if case .success(let response) = result,
                       let symbol = Self.ticker(from: response.request.url) {
                        SymbolBrandColorStore.shared.ingestAsync(symbol: symbol, image: response.image)
                    }
                }
            } else {
                generatedBadge
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func logoContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(width: size, height: size)
            .background(Color(.tertiarySystemGroupedBackground))
            .clipShape(logoShape)
    }

    @ViewBuilder
    private var generatedBadge: some View {
        if usesGlass {
            if #available(iOS 26.0, *) {
                generatedBadgeContent
                    .glassEffect(.regular.tint(glassTint), in: .rect(cornerRadius: size * 0.28))
            } else {
                generatedBadgeContent
                    .background(.regularMaterial, in: logoShape)
            }
        } else {
            generatedBadgeContent
        }
    }

    private var generatedBadgeContent: some View {
        ZStack {
            logoShape
                .fill(materialBacking)

            Text(symbolMark)
                .font(.system(size: symbolMarkFontSize, weight: .black, design: .rounded))
                .foregroundStyle(.primary.opacity(0.86))
                .lineLimit(1)
                .minimumScaleFactor(0.78)
                .padding(.horizontal, symbolMarkHorizontalPadding)
        }
        .frame(width: size, height: size)
        .overlay {
            logoShape
                .strokeBorder(Color(.separator).opacity(borderOpacity), lineWidth: max(0.7, size * 0.014))
        }
    }

    private var logoShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
    }

    private var glassTint: Color {
        colorScheme == .light ? Color.black.opacity(0.08) : Color.white.opacity(0.08)
    }

    private var materialBacking: Color {
        colorScheme == .light ? Color(.systemFill).opacity(0.46) : Color(.secondarySystemFill).opacity(0.70)
    }

    private var borderOpacity: Double {
        colorScheme == .light ? 0.22 : 0.16
    }

    private var normalizedSymbol: String {
        symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private var symbolMark: String {
        let primarySymbol = normalizedSymbol
            .split { character in
                character == "." || character == "/" || character == "-"
            }
            .first
            .map(String.init) ?? normalizedSymbol
        let compactSymbol = primarySymbol.filter { character in
            character.isLetter || character.isNumber
        }
        let fallbackSymbol = normalizedSymbol.filter { character in
            character.isLetter || character.isNumber
        }
        let mark = compactSymbol.isEmpty ? fallbackSymbol : compactSymbol

        guard !mark.isEmpty else {
            return "?"
        }

        return mark.count <= 4 ? mark : String(mark.prefix(4))
    }

    private var symbolMarkFontSize: CGFloat {
        switch symbolMark.count {
        case 0...2:
            max(10, size * 0.34)
        case 3:
            max(9, size * 0.29)
        default:
            max(8, size * 0.26)
        }
    }

    private var symbolMarkHorizontalPadding: CGFloat {
        switch symbolMark.count {
        case 0...2:
            max(3, size * 0.10)
        case 3:
            max(3, size * 0.08)
        default:
            max(2, size * 0.06)
        }
    }

    private var logoURL: URL? {
        guard !normalizedSymbol.isEmpty, !logoDevAPIKey.isEmpty else {
            return nil
        }

        var components = URLComponents()
        components.scheme = "https"
        components.host = "img.logo.dev"
        components.path = "/ticker/\(normalizedSymbol)"
        components.queryItems = [
            URLQueryItem(name: "token", value: logoDevAPIKey),
            URLQueryItem(name: "size", value: String(Int(ceil(size * 2)))),
            URLQueryItem(name: "format", value: "png"),
            URLQueryItem(name: "retina", value: "true"),
            URLQueryItem(name: "theme", value: "dark"),
            URLQueryItem(name: "fallback", value: "404")
        ]
        return components.url
    }

    private var shouldUseLogoDev: Bool {
        guard app.isLogoDevEnabled, !logoDevAPIKey.isEmpty else {
            return false
        }

        let catalogRecord = app.lookupSearchAsset(symbol: normalizedSymbol)
        let cleanedAssetName = cleanedMetadata(assetName)
        let resolvedAssetClass = cleanedMetadata(assetClass) ?? catalogRecord?.assetClass
        let resolvedName = cleanedAssetName ?? catalogRecord?.displayName
        let resolvedExchange = cleanedMetadata(exchange) ?? catalogRecord?.exchange
        let resolvedIsETF = isETF ?? catalogRecord?.isETF

        return Self.supportsLogoDev(
            symbol: normalizedSymbol,
            assetClass: resolvedAssetClass,
            assetCategory: assetCategory,
            assetName: resolvedName,
            exchange: resolvedExchange,
            isETF: resolvedIsETF
        )
    }

    private func cleanedMetadata(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              trimmed != AppFormatter.placeholder else {
            return nil
        }
        return trimmed
    }

    nonisolated static func supportsLogoDev(
        symbol: String,
        assetClass: String? = nil,
        assetCategory: PositionAssetCategory? = nil,
        assetName: String? = nil,
        exchange: String? = nil,
        isETF: Bool? = nil
    ) -> Bool {
        let normalizedSymbol = symbol
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: " ", with: "")
        guard !normalizedSymbol.isEmpty else {
            return false
        }

        if let assetCategory, assetCategory != .stock {
            return false
        }

        if isETF == true {
            return false
        }

        let normalizedAssetClass = assetClass?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
        if !normalizedAssetClass.isEmpty {
            let isEquityClass = normalizedAssetClass == "us_equity"
                || normalizedAssetClass.contains("equity")
                || normalizedAssetClass.contains("stock")
            if !isEquityClass {
                return false
            }
        }

        let resolvedCategory = PositionAssetCategory(
            symbol: normalizedSymbol,
            assetClass: normalizedAssetClass.isEmpty ? nil : normalizedAssetClass
        )
        guard resolvedCategory == .stock else {
            return false
        }

        let normalizedName = assetName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
        let normalizedExchange = exchange?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased() ?? ""
        if SearchableAssetRecord.detectETF(nameLower: normalizedName, exchangeUpper: normalizedExchange) {
            return false
        }

        return true
    }

    nonisolated static func ticker(from url: URL?) -> String? {
        guard let components = url?.pathComponents,
              let tickerIndex = components.firstIndex(of: "ticker"),
              tickerIndex + 1 < components.count else {
            return nil
        }
        let candidate = components[tickerIndex + 1]
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        return candidate.isEmpty ? nil : candidate
    }

    private var logoDevAPIKey: String {
        app.trimmedLogoDevAPIKey
    }

}
