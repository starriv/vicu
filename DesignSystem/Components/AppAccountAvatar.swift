import SwiftUI

struct AppAccountAvatar: View {
    @Environment(\.colorScheme) private var colorScheme

    let size: CGFloat
    let iconSize: CGFloat

    init(size: CGFloat, iconSize: CGFloat) {
        self.size = size
        self.iconSize = iconSize
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [Color(red: 0.14, green: 0.15, blue: 0.18), Color(red: 0.08, green: 0.09, blue: 0.11)]
                            : [Color(red: 0.98, green: 0.985, blue: 0.995), Color(red: 0.92, green: 0.935, blue: 0.96)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            VicuBrandMark()
                .frame(width: iconSize * 0.64, height: iconSize * 0.64)
        }
        .frame(width: iconSize, height: iconSize)
        .clipShape(Circle())
        .overlay(
            Circle()
                .strokeBorder(
                    colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08),
                    lineWidth: 0.5
                )
        )
        .frame(width: size, height: size)
    }
}

/// Reusable vector Vicu "V" brand mark matching the layered iOS 26 App Icon:
/// descending coral-red bar behind ascending emerald-mint bar.
struct VicuBrandMark: View {
    var body: some View {
        Canvas { context, canvasSize in
            let side = min(canvasSize.width, canvasSize.height)
            let originX = (canvasSize.width - side) / 2
            let originY = (canvasSize.height - side) / 2

            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: originX + x * side, y: originY + y * side)
            }

            let lineWidth = side * 0.255
            let strokeStyle = StrokeStyle(lineWidth: lineWidth, lineCap: .round)

            let topLeft = point(0.20, 0.22)
            let bottom = point(0.50, 0.78)
            let topRight = point(0.80, 0.22)

            var leftPath = Path()
            leftPath.move(to: topLeft)
            leftPath.addLine(to: bottom)

            let dipGradient = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [
                    Color(red: 1.0, green: 0.271, blue: 0.227),
                    Color(red: 0.882, green: 0.114, blue: 0.282)
                ]),
                startPoint: topLeft,
                endPoint: bottom
            )
            context.stroke(leftPath, with: dipGradient, style: strokeStyle)

            var rightPath = Path()
            rightPath.move(to: bottom)
            rightPath.addLine(to: topRight)

            let rallyGradient = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [
                    Color(red: 0.204, green: 0.827, blue: 0.600).opacity(0.92),
                    Color(red: 0.063, green: 0.725, blue: 0.506).opacity(0.90),
                    Color(red: 0.020, green: 0.588, blue: 0.412).opacity(0.92)
                ]),
                startPoint: topRight,
                endPoint: bottom
            )
            context.stroke(rightPath, with: rallyGradient, style: strokeStyle)
        }
        .accessibilityHidden(true)
    }
}
