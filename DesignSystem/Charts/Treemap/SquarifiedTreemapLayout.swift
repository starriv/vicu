import CoreGraphics

/// Squarified treemap layout (Bruls, Huizing and van Wijk, 2000), following the
/// row-building rule of d3-hierarchy's `treemapSquarify`: rows are filled along
/// the shorter side of the remaining rectangle while that keeps cells close to
/// `ratio`.
enum SquarifiedTreemapLayout {
    static let goldenRatio: Double = (1 + 5.0.squareRoot()) / 2

    /// One rectangle per weight, in input order, tiling `size` with areas
    /// proportional to the weights. Pass weights largest first: the big cells
    /// then land at the leading edge. A weight that is not a positive finite
    /// number gets `.zero`.
    static func rects(
        weights: [Double],
        in size: CGSize,
        ratio: Double = goldenRatio
    ) -> [CGRect] {
        var result = [CGRect](repeating: .zero, count: weights.count)
        let indices = weights.indices.filter { weights[$0].isFinite && weights[$0] > 0 }
        guard !indices.isEmpty,
              size.width.isFinite,
              size.height.isFinite,
              size.width > 0,
              size.height > 0,
              ratio.isFinite,
              ratio > 0 else {
            return result
        }

        let maxWeight = indices.reduce(0.0) { max($0, weights[$1]) }
        guard maxWeight.isFinite, maxWeight > 0 else {
            return result
        }

        let normalizedWeights = indices.map { weights[$0] / maxWeight }
        var suffixSums = [Double](repeating: 0, count: normalizedWeights.count)
        var runningSum = 0.0
        for idx in normalizedWeights.indices.reversed() {
            runningSum += normalizedWeights[idx]
            suffixSums[idx] = runningSum
        }

        var x0 = 0.0
        var y0 = 0.0
        let x1 = Double(size.width)
        let y1 = Double(size.height)
        var start = 0

        while start < indices.count {
            let dx = x1 - x0
            let dy = y1 - y0
            let remaining = suffixSums[start]
            guard dx > 0, dy > 0, remaining.isFinite, remaining > 0 else {
                break
            }

            var end = start + 1
            var rowSum = normalizedWeights[start]
            var rowMin = rowSum
            var rowMax = rowSum
            let alpha = max(dy / dx, dx / dy) / (remaining * ratio)
            var beta = rowSum * rowSum * alpha
            var worst = max(rowMax / beta, beta / rowMin)

            while end < indices.count {
                let weight = normalizedWeights[end]
                let candidateSum = rowSum + weight
                let candidateMin = min(rowMin, weight)
                let candidateMax = max(rowMax, weight)
                beta = candidateSum * candidateSum * alpha
                let candidateWorst = max(candidateMax / beta, beta / candidateMin)
                if candidateWorst > worst {
                    break
                }

                rowSum = candidateSum
                rowMin = candidateMin
                rowMax = candidateMax
                worst = candidateWorst
                end += 1
            }

            let isLastRow = end == indices.count
            if dx < dy {
                // Row across the width, cells side by side.
                let rowHeight = isLastRow ? dy : min(dy, dy * rowSum / remaining)
                var x = x0
                for position in start..<end {
                    let index = indices[position]
                    let remainingWidth = max(0, x1 - x)
                    let width = position == end - 1
                        ? remainingWidth
                        : min(remainingWidth, dx * normalizedWeights[position] / rowSum)
                    result[index] = CGRect(x: x, y: y0, width: width, height: rowHeight)
                    x += width
                }
                y0 += rowHeight
            } else {
                // Column down the height, cells stacked.
                let columnWidth = isLastRow ? dx : min(dx, dx * rowSum / remaining)
                var y = y0
                for position in start..<end {
                    let index = indices[position]
                    let remainingHeight = max(0, y1 - y)
                    let height = position == end - 1
                        ? remainingHeight
                        : min(remainingHeight, dy * normalizedWeights[position] / rowSum)
                    result[index] = CGRect(x: x0, y: y, width: columnWidth, height: height)
                    y += height
                }
                x0 += columnWidth
            }

            start = end
        }

        return result
    }
}
