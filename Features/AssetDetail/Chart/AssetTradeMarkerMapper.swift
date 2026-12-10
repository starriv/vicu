import Foundation

struct AssetTradeExecution: Equatable, Hashable, Sendable {
    let id: String
    let symbol: String
    let side: FinancialChartTradeSide
    let executedAt: Date
    let quantity: Double
    let price: Double
}

struct AssetChartTradeMarkerSet: Equatable, Sendable {
    let markers: [FinancialChartTradeMarker]
    let digest: Int
    private let markersByTimestamp: [TimeInterval: [FinancialChartTradeMarker]]

    static let empty = AssetChartTradeMarkerSet(markers: [])

    init(markers: [FinancialChartTradeMarker]) {
        self.markers = markers
        self.digest = FinancialChartSeries.tradeMarkersDigest(for: markers)
        var byTimestamp: [TimeInterval: [FinancialChartTradeMarker]] = [:]
        byTimestamp.reserveCapacity(markers.count)
        for marker in markers {
            byTimestamp[marker.barDate.timeIntervalSince1970, default: []].append(marker)
        }
        self.markersByTimestamp = byTimestamp
    }

    var isEmpty: Bool {
        markers.isEmpty
    }

    func markers(for point: AssetChartPoint, xTolerance: Double = 0.55) -> [FinancialChartTradeMarker] {
        guard !markers.isEmpty else {
            return []
        }

        if let exact = markersByTimestamp[point.date.timeIntervalSince1970] {
            return exact
        }

        guard xTolerance > 0 else {
            return []
        }

        let targetX = point.xPosition
        var low = 0
        var high = markers.count
        while low < high {
            let mid = (low + high) / 2
            if markers[mid].x < targetX - xTolerance {
                low = mid + 1
            } else {
                high = mid
            }
        }

        var matched: [FinancialChartTradeMarker] = []
        var idx = low
        while idx < markers.count && markers[idx].x <= targetX + xTolerance {
            matched.append(markers[idx])
            idx += 1
        }
        return matched
    }
}

enum AssetTradeMarkerMapper {
    static let historyLookbackDays = 400

    private static let nyTimeZone = TimeZone(identifier: "America/New_York") ?? TimeZone(secondsFromGMT: -5 * 3600) ?? .gmt

    static func historyStartDate(now: Date = Date()) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = nyTimeZone
        return calendar.date(byAdding: .day, value: -historyLookbackDays, to: now) ?? now.addingTimeInterval(-Double(historyLookbackDays) * 86_400)
    }

    static func executions(from orders: [AlpacaOrder], symbol: String) -> [AssetTradeExecution] {
        let normalizedSymbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalizedSymbol.isEmpty, !orders.isEmpty else {
            return []
        }

        var flattened: [AlpacaOrder] = []
        flattened.reserveCapacity(orders.count)
        var seenIDs = Set<String>()

        func collect(_ list: [AlpacaOrder]) {
            for order in list where !order.isMultiLegOptionOrder {
                if order.id.isEmpty || seenIDs.insert(order.id).inserted {
                    flattened.append(order)
                }
                if let legs = order.legs, !legs.isEmpty {
                    collect(legs)
                }
            }
        }
        collect(orders)

        var results: [AssetTradeExecution] = []
        results.reserveCapacity(flattened.count)

        for order in flattened {
            guard order.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == normalizedSymbol else {
                continue
            }

            let rawSide = order.side?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let side: FinancialChartTradeSide
            switch rawSide {
            case "buy":
                side = .buy
            case "sell":
                side = .sell
            default:
                continue
            }

            guard let qtyText = order.filledQuantity?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let qty = Double(qtyText),
                  qty.isFinite, qty > 0,
                  let priceText = order.filledAveragePrice?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let price = Double(priceText),
                  price.isFinite, price > 0 else {
                continue
            }

            let status = order.status?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            let executedAt: Date?
            if let filledDate = AlpacaDateParser.date(order.filledAt) {
                executedAt = filledDate
            } else if status == "filled" || status == "partially_filled" {
                executedAt = AlpacaDateParser.date(order.updatedAt)
            } else {
                executedAt = nil
            }

            guard let executedAt else {
                continue
            }

            results.append(
                AssetTradeExecution(
                    id: order.id,
                    symbol: normalizedSymbol,
                    side: side,
                    executedAt: executedAt,
                    quantity: qty,
                    price: price
                )
            )
        }

        results.sort { lhs, rhs in
            if lhs.executedAt == rhs.executedAt {
                return lhs.id < rhs.id
            }
            return lhs.executedAt < rhs.executedAt
        }
        return results
    }

    static func map(
        executions: [AssetTradeExecution],
        onto points: [FinancialChartPoint],
        range: AssetChartRange
    ) -> AssetChartTradeMarkerSet {
        guard !executions.isEmpty, !points.isEmpty,
              let firstPoint = points.first,
              let lastPoint = points.last else {
            return .empty
        }

        var nyCalendar = Calendar(identifier: .gregorian)
        nyCalendar.timeZone = nyTimeZone

        let isDailyRange = range == .oneMonth || range == .threeMonths || range == .yearToDate
        let windowLowerBound: Date
        let windowUpperBound: Date
        switch range {
        case .oneDay:
            let overnightSessionStart = nyCalendar.startOfDay(for: firstPoint.date).addingTimeInterval(-4 * 3600)
            let lastDayEnd = nyCalendar.date(byAdding: .day, value: 1, to: nyCalendar.startOfDay(for: lastPoint.date))
                ?? lastPoint.date.addingTimeInterval(20 * 60)
            windowLowerBound = min(firstPoint.date.addingTimeInterval(-5 * 60), overnightSessionStart)
            windowUpperBound = max(lastPoint.date.addingTimeInterval(20 * 60), lastDayEnd)
        case .oneWeek:
            windowLowerBound = firstPoint.date.addingTimeInterval(-15 * 60)
            windowUpperBound = lastPoint.date.addingTimeInterval(20 * 3600)
        case .oneMonth, .threeMonths, .yearToDate:
            windowLowerBound = nyCalendar.startOfDay(for: firstPoint.date)
            windowUpperBound = nyCalendar.date(byAdding: .day, value: 1, to: nyCalendar.startOfDay(for: lastPoint.date))
                ?? lastPoint.date.addingTimeInterval(86_400)
        case .oneYear:
            windowLowerBound = nyCalendar.startOfDay(for: firstPoint.date)
            windowUpperBound = lastPoint.date.addingTimeInterval(7 * 86_400)
        }

        let startExecIndex = lowerBoundExecutionIndex(for: windowLowerBound, in: executions)
        guard startExecIndex < executions.count,
              executions[startExecIndex].executedAt <= windowUpperBound else {
            return .empty
        }

        var dailyIndexByKey: [Int: Int] = [:]
        if isDailyRange {
            dailyIndexByKey.reserveCapacity(points.count)
            for (index, point) in points.enumerated() {
                dailyIndexByKey[nyDayKey(for: point.date, calendar: nyCalendar)] = index
            }
        }

        struct BucketKey: Hashable {
            let barIndex: Int
            let side: FinancialChartTradeSide
        }

        struct BucketAccumulator {
            var totalQuantity: Double = 0
            var weightedPriceSum: Double = 0
            var fillCount: Int = 0
        }

        var buckets: [BucketKey: BucketAccumulator] = [:]

        for execIndex in startExecIndex..<executions.count {
            let execution = executions[execIndex]
            if execution.executedAt > windowUpperBound {
                break
            }

            let matchedIndex: Int?
            if range == .oneDay {
                matchedIndex = matchFiveMinuteIntradayBarIndex(
                    for: execution.executedAt,
                    in: points,
                    calendar: nyCalendar
                )
            } else if isDailyRange {
                matchedIndex = matchDailyBarIndex(
                    for: execution.executedAt,
                    in: points,
                    dayIndexByKey: dailyIndexByKey,
                    calendar: nyCalendar
                )
            } else if range == .oneYear {
                matchedIndex = matchWeeklyBarIndex(
                    for: execution.executedAt,
                    in: points,
                    calendar: nyCalendar
                )
            } else {
                matchedIndex = matchFifteenMinuteBarIndex(
                    for: execution.executedAt,
                    in: points
                )
            }

            guard let barIndex = matchedIndex else {
                continue
            }

            let key = BucketKey(barIndex: barIndex, side: execution.side)
            var acc = buckets[key] ?? BucketAccumulator()
            acc.totalQuantity += execution.quantity
            acc.weightedPriceSum += execution.quantity * execution.price
            acc.fillCount += 1
            buckets[key] = acc
        }

        guard !buckets.isEmpty else {
            return .empty
        }

        let sortedEntries = buckets.sorted { lhs, rhs in
            if lhs.key.barIndex == rhs.key.barIndex {
                return lhs.key.side == .buy && rhs.key.side == .sell
            }
            return lhs.key.barIndex < rhs.key.barIndex
        }

        var markers: [FinancialChartTradeMarker] = []
        markers.reserveCapacity(sortedEntries.count)

        for (key, acc) in sortedEntries {
            guard acc.totalQuantity > 0 else { continue }
            let bar = points[key.barIndex]
            let avgPrice = acc.weightedPriceSum / acc.totalQuantity
            markers.append(
                FinancialChartTradeMarker(
                    id: "\(key.barIndex)-\(key.side.rawValue)-\(Int(bar.timestamp))",
                    side: key.side,
                    x: bar.x,
                    barDate: bar.date,
                    averagePrice: avgPrice,
                    totalQuantity: acc.totalQuantity,
                    fillCount: acc.fillCount,
                    barClose: bar.close,
                    barHigh: bar.high,
                    barLow: bar.low
                )
            )
        }

        return AssetChartTradeMarkerSet(markers: markers)
    }

    private static func lowerBoundExecutionIndex(
        for targetDate: Date,
        in executions: [AssetTradeExecution]
    ) -> Int {
        var low = 0
        var high = executions.count
        while low < high {
            let mid = (low + high) / 2
            if executions[mid].executedAt < targetDate {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low
    }

    private static func matchFiveMinuteIntradayBarIndex(
        for date: Date,
        in points: [FinancialChartPoint],
        calendar: Calendar
    ) -> Int? {
        guard let first = points.first, let last = points.last else {
            return nil
        }

        let overnightSessionStart = calendar.startOfDay(for: first.date).addingTimeInterval(-4 * 3600)
        let lastDayEnd = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: last.date))
            ?? last.date.addingTimeInterval(20 * 60)
        let lowerBound = min(first.date.addingTimeInterval(-5 * 60), overnightSessionStart)
        let upperBound = max(last.date.addingTimeInterval(20 * 60), lastDayEnd)
        guard date >= lowerBound && date <= upperBound else {
            return nil
        }

        if date <= first.date {
            return 0
        }
        if date >= last.date {
            return points.count - 1
        }

        let idx = lastIndexAtOrBefore(date, in: points)
        if idx + 1 < points.count {
            let deltaPrev = abs(date.timeIntervalSince(points[idx].date))
            let deltaNext = abs(points[idx + 1].date.timeIntervalSince(date))
            if deltaPrev < 5 * 60 {
                return idx
            }
            let execDay = nyDayKey(for: date, calendar: calendar)
            let prevDay = nyDayKey(for: points[idx].date, calendar: calendar)
            let nextDay = nyDayKey(for: points[idx + 1].date, calendar: calendar)
            if min(deltaPrev, deltaNext) <= 30 * 60 || execDay == prevDay || execDay == nextDay {
                return deltaPrev <= deltaNext ? idx : (idx + 1)
            }
            return nil
        }

        return idx
    }

    private static func nyDayKey(for date: Date, calendar: Calendar) -> Int {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return (components.year ?? 0) * 10_000 + (components.month ?? 0) * 100 + (components.day ?? 0)
    }

    private static func matchDailyBarIndex(
        for date: Date,
        in points: [FinancialChartPoint],
        dayIndexByKey: [Int: Int],
        calendar: Calendar
    ) -> Int? {
        let key = nyDayKey(for: date, calendar: calendar)
        if let exact = dayIndexByKey[key] {
            return exact
        }

        guard let first = points.first, let last = points.last else {
            return nil
        }

        let firstDayStart = calendar.startOfDay(for: first.date)
        let lastDayEnd = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: last.date)) ?? last.date.addingTimeInterval(86_400)
        guard date >= firstDayStart && date <= lastDayEnd else {
            return nil
        }

        let idx = nearestDateIndex(for: date, in: points)
        if abs(points[idx].date.timeIntervalSince(date)) <= 48 * 3600 {
            return idx
        }
        return nil
    }

    private static func matchWeeklyBarIndex(
        for date: Date,
        in points: [FinancialChartPoint],
        calendar: Calendar
    ) -> Int? {
        guard let first = points.first, let last = points.last else {
            return nil
        }

        let firstDayStart = calendar.startOfDay(for: first.date)
        let maxEnd = last.date.addingTimeInterval(7 * 86_400)
        guard date >= firstDayStart && date <= maxEnd else {
            return nil
        }

        if date < first.date {
            return 0
        }

        let idx = lastIndexAtOrBefore(date, in: points)
        return idx
    }

    private static func matchFifteenMinuteBarIndex(
        for date: Date,
        in points: [FinancialChartPoint]
    ) -> Int? {
        guard let first = points.first, let last = points.last else {
            return nil
        }

        let lowerBound = first.date.addingTimeInterval(-15 * 60)
        let upperBound = last.date.addingTimeInterval(20 * 3600)
        guard date >= lowerBound && date <= upperBound else {
            return nil
        }

        if date <= first.date {
            return 0
        }

        let idx = lastIndexAtOrBefore(date, in: points)
        if idx + 1 < points.count {
            let deltaPrev = abs(date.timeIntervalSince(points[idx].date))
            let deltaNext = abs(points[idx + 1].date.timeIntervalSince(date))
            if deltaPrev <= 15 * 60 {
                return idx
            }
            return deltaPrev <= deltaNext ? idx : (idx + 1)
        }
        return idx
    }

    private static func lastIndexAtOrBefore(_ date: Date, in points: [FinancialChartPoint]) -> Int {
        var low = 0
        var high = points.count
        while low < high {
            let mid = (low + high) / 2
            if points[mid].date <= date {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return max(low - 1, 0)
    }

    private static func nearestDateIndex(for date: Date, in points: [FinancialChartPoint]) -> Int {
        let idx = lastIndexAtOrBefore(date, in: points)
        guard idx + 1 < points.count else {
            return idx
        }
        let d0 = abs(date.timeIntervalSince(points[idx].date))
        let d1 = abs(points[idx + 1].date.timeIntervalSince(date))
        return d0 <= d1 ? idx : (idx + 1)
    }
}
