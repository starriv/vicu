import Foundation
import OSLog
import RxSwift

protocol VicuMarketStreaming: Sendable {
    func stream(symbol: String, includeDepth: Bool) -> Observable<AssetRealtimeEvent>
    func reset()
}

extension VicuMarketStreaming {
    func stream(symbol: String) -> Observable<AssetRealtimeEvent> {
        stream(symbol: symbol, includeDepth: false)
    }
}

struct NoopVicuMarketStreamClient: VicuMarketStreaming {
    func stream(symbol: String, includeDepth: Bool) -> Observable<AssetRealtimeEvent> {
        Observable.empty()
    }

    func reset() {}
}

/// Multiplexes `/ws/v1/market/quotes` (`VICU-SIG-V1` signed WebSocket upgrade) across active symbol subscribers
/// for pure OAuth (`vicuManaged`) mode (`docs/broker-abstraction-and-oauth.md` §5.5).
final class VicuMarketStreamClient: VicuMarketStreaming, @unchecked Sendable {
    private static let logger = Logger(subsystem: "com.starriv.vicu", category: "VicuMarketStream")

    private struct SubscriberEntry {
        let id: UUID
        let symbol: String
        let includeDepth: Bool
        let observer: AnyObserver<AssetRealtimeEvent>
    }

    private struct DepthSignature: Equatable {
        let askPrice: Double?
        let askSize: Double?
        let bidPrice: Double?
        let bidSize: Double?
    }

    private struct OutboundFrame: Encodable {
        let action: String
        let symbols: [String]?
    }

    private struct InboundEnvelope: Decodable {
        struct SnapshotPayload: Decodable {
            let symbol: String?
            let lastDone: Double?
            let effectivePrice: Double?
            let timestamp: Int64?
            let effectiveTimestamp: Int64?

            enum CodingKeys: String, CodingKey {
                case symbol
                case lastDone = "last_done"
                case effectivePrice = "effective_price"
                case timestamp
                case effectiveTimestamp = "effective_timestamp"
            }
        }

        struct QuotePayload: Decodable {
            let symbol: String?
            let lastDone: Double?
            let effectivePrice: Double?
            let volume: Int64?
            let timestamp: Int64?
            let effectiveTimestamp: Int64?

            enum CodingKeys: String, CodingKey {
                case symbol
                case lastDone = "last_done"
                case effectivePrice = "effective_price"
                case volume
                case timestamp
                case effectiveTimestamp = "effective_timestamp"
            }
        }

        let type: String?
        let snapshot: SnapshotPayload?
        let quote: QuotePayload?
        let message: String?
    }

    private let connect: VicuConnectTransport
    private let urlSession: URLSession
    private let depthPollIntervalNanoseconds: UInt64
    private let lock = NSLock()
    private var subscribers: [UUID: SubscriberEntry] = [:]
    private var activeTask: URLSessionWebSocketTask?
    private var receiveLoopTask: Task<Void, Never>?
    private var pingLoopTask: Task<Void, Never>?
    private var depthPollTask: Task<Void, Never>?
    private var subscribedSymbols = Set<String>()
    private var connectionGeneration = 0
    private var depthGeneration = 0
    private var lastDepthBySymbol: [String: (signature: DepthSignature, quote: AlpacaRealtimeQuote)] = [:]

    init(
        connect: VicuConnectTransport,
        urlSession: URLSession = URLSession(configuration: .default),
        depthPollIntervalNanoseconds: UInt64 = 3_000_000_000
    ) {
        self.connect = connect
        self.urlSession = urlSession
        self.depthPollIntervalNanoseconds = depthPollIntervalNanoseconds
    }

    func stream(symbol: String, includeDepth: Bool) -> Observable<AssetRealtimeEvent> {
        let normalized = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalized.isEmpty else {
            return Observable.empty()
        }

        return Observable.create { [weak self] observer in
            guard let self else {
                observer.onCompleted()
                return Disposables.create()
            }

            let id = UUID()
            observer.onNext(.connection(.connecting))
            self.addSubscriber(id: id, symbol: normalized, includeDepth: includeDepth, observer: observer)

            return Disposables.create { [weak self] in
                self?.removeSubscriber(id: id)
            }
        }
    }

    func reset() {
        let (taskToCancel, depthTaskToCancel): (URLSessionWebSocketTask?, Task<Void, Never>?) = lock.withLock {
            connectionGeneration += 1
            depthGeneration += 1
            subscribedSymbols.removeAll()
            lastDepthBySymbol.removeAll()
            receiveLoopTask?.cancel()
            receiveLoopTask = nil
            pingLoopTask?.cancel()
            pingLoopTask = nil
            let depthTask = depthPollTask
            depthPollTask = nil
            let task = activeTask
            activeTask = nil
            return (task, depthTask)
        }
        depthTaskToCancel?.cancel()
        taskToCancel?.cancel(with: .normalClosure, reason: nil)
    }

    private func addSubscriber(
        id: UUID,
        symbol: String,
        includeDepth: Bool,
        observer: AnyObserver<AssetRealtimeEvent>
    ) {
        var shouldStartSocket = false
        var immediateTask: URLSessionWebSocketTask?
        var shouldSendSubscribe = false
        var shouldStartDepthPoll = false
        var cachedDepthQuote: AlpacaRealtimeQuote?

        lock.lock()
        subscribers[id] = SubscriberEntry(
            id: id,
            symbol: symbol,
            includeDepth: includeDepth,
            observer: observer
        )
        if activeTask == nil && receiveLoopTask == nil {
            shouldStartSocket = true
        } else if let task = activeTask {
            immediateTask = task
            if subscribedSymbols.insert(symbol).inserted {
                shouldSendSubscribe = true
            }
        }
        if includeDepth {
            cachedDepthQuote = lastDepthBySymbol[symbol]?.quote
            if depthPollTask == nil {
                shouldStartDepthPoll = true
            }
        }
        lock.unlock()

        if let cachedDepthQuote {
            observer.onNext(.quote(cachedDepthQuote))
        }

        if shouldStartSocket {
            startSocketIfNeeded()
        } else if let immediateTask {
            observer.onNext(.connection(.live))
            if shouldSendSubscribe {
                Task {
                    await self.sendFrame(OutboundFrame(action: "subscribe", symbols: [symbol]), on: immediateTask)
                }
            }
        }

        if shouldStartDepthPoll {
            startDepthPollLoop()
        }
    }

    private func removeSubscriber(id: UUID) {
        var symbolToUnsubscribe: String?
        var shouldCloseAll = false
        var activeSocket: URLSessionWebSocketTask?
        var depthTaskToCancel: Task<Void, Never>?

        lock.lock()
        if let removed = subscribers.removeValue(forKey: id) {
            let stillWanted = subscribers.values.contains { $0.symbol == removed.symbol }
            if !stillWanted && subscribedSymbols.remove(removed.symbol) != nil {
                symbolToUnsubscribe = removed.symbol
            }
            let stillWantedDepth = subscribers.values.contains { $0.symbol == removed.symbol && $0.includeDepth }
            if !stillWantedDepth {
                lastDepthBySymbol.removeValue(forKey: removed.symbol)
            }
        }
        if !subscribers.values.contains(where: \.includeDepth) {
            depthGeneration += 1
            depthTaskToCancel = depthPollTask
            depthPollTask = nil
        }
        activeSocket = activeTask
        shouldCloseAll = subscribers.isEmpty
        lock.unlock()

        depthTaskToCancel?.cancel()

        if shouldCloseAll {
            reset()
        } else if let symbolToUnsubscribe, let activeSocket {
            Task {
                await self.sendFrame(OutboundFrame(action: "unsubscribe", symbols: [symbolToUnsubscribe]), on: activeSocket)
            }
        }
    }

    private func startSocketIfNeeded() {
        let generation: Int = lock.withLock {
            connectionGeneration += 1
            return connectionGeneration
        }

        let loopTask = Task { [weak self] in
            guard let self else { return }
            await self.runConnectionLoop(generation: generation)
        }

        lock.withLock {
            receiveLoopTask?.cancel()
            receiveLoopTask = loopTask
        }
    }

    private func runConnectionLoop(generation: Int) async {
        var backoffNanoseconds: UInt64 = 1_000_000_000

        while !Task.isCancelled {
            let wantedSymbols: [String] = lock.withLock {
                guard connectionGeneration == generation, !subscribers.isEmpty else {
                    return []
                }
                return Array(Set(subscribers.values.map(\.symbol))).sorted()
            }

            guard !wantedSymbols.isEmpty else {
                return
            }

            do {
                let signedRequest = try await connect.signedWebSocketUpgradeRequest()
                let wsTask = urlSession.webSocketTask(with: signedRequest)

                // Recompute the wanted set under the lock *after* the (possibly slow) signing/refresh await:
                // subscribers added while connecting saw `activeTask == nil` and sent no subscribe of their own.
                let acceptedSymbols = lock.withLock { () -> [String]? in
                    guard connectionGeneration == generation, !subscribers.isEmpty else {
                        return nil
                    }
                    activeTask = wsTask
                    let current = Set(subscribers.values.map(\.symbol))
                    subscribedSymbols = current
                    return current.sorted()
                }

                guard let acceptedSymbols else {
                    wsTask.cancel(with: .normalClosure, reason: nil)
                    return
                }

                wsTask.resume()
                await sendFrame(OutboundFrame(action: "subscribe", symbols: acceptedSymbols), on: wsTask)
                startPingLoop(for: wsTask, generation: generation)

                // Only report `.live` and reset the backoff once the server actually delivered a frame;
                // a rejected upgrade (401 / 403) surfaces as a `receive()` error and must keep backing off.
                try await receiveMessages(from: wsTask, generation: generation) { [weak self] in
                    backoffNanoseconds = 1_000_000_000
                    self?.broadcast(.connection(.live))
                }
            } catch VicuServerError.unauthenticatedSession {
                broadcast(.connection(.reconnecting(VicuServerError.unauthenticatedSession.localizedDescription)))
                return
            } catch {
                if Task.isCancelled {
                    return
                }
                Self.logger.debug("Vicu market WS disconnected: \(error.localizedDescription, privacy: .public)")
                broadcast(.connection(.reconnecting(error.localizedDescription)))
                try? await Task.sleep(nanoseconds: backoffNanoseconds)
                backoffNanoseconds = min(backoffNanoseconds * 2, 15_000_000_000)
            }
        }
    }

    private func startPingLoop(for wsTask: URLSessionWebSocketTask, generation: Int) {
        let task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 25_000_000_000)
                guard let self, !Task.isCancelled else { return }
                let stillActive = self.lock.withLock {
                    self.connectionGeneration == generation && self.activeTask === wsTask
                }
                guard stillActive else { return }
                await self.sendFrame(OutboundFrame(action: "ping", symbols: nil), on: wsTask)
            }
        }
        lock.withLock {
            pingLoopTask?.cancel()
            pingLoopTask = task
        }
    }

    private func receiveMessages(
        from wsTask: URLSessionWebSocketTask,
        generation: Int,
        onFirstMessage: () -> Void
    ) async throws {
        let decoder = JSONDecoder()
        var didReceiveFirstMessage = false
        while !Task.isCancelled {
            let isCurrent = lock.withLock {
                connectionGeneration == generation && activeTask === wsTask
            }
            guard isCurrent else { return }

            let message = try await wsTask.receive()
            if !didReceiveFirstMessage {
                didReceiveFirstMessage = true
                onFirstMessage()
            }
            let data: Data
            switch message {
            case .string(let text):
                data = Data(text.utf8)
            case .data(let raw):
                data = raw
            @unknown default:
                continue
            }

            guard let envelope = try? decoder.decode(InboundEnvelope.self, from: data) else {
                continue
            }

            switch envelope.type {
            case "snapshot":
                if let snap = envelope.snapshot,
                   let symbol = snap.symbol?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                   !symbol.isEmpty {
                    let price = (snap.effectivePrice ?? 0) > 0 ? snap.effectivePrice : snap.lastDone
                    if let price, price > 0 {
                        let epoch = (snap.effectiveTimestamp ?? 0) > 0 ? snap.effectiveTimestamp : snap.timestamp
                        let ts = epoch.flatMap { $0 > 0 ? VicuProtoJSON.formatTimestamp(Date(timeIntervalSince1970: TimeInterval($0))) : nil }
                        emitTrade(symbol: symbol, price: price, timestamp: ts)
                    }
                }
            case "quote":
                if let q = envelope.quote,
                   let symbol = q.symbol?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                   !symbol.isEmpty {
                    let price = (q.effectivePrice ?? 0) > 0 ? q.effectivePrice : q.lastDone
                    if let price, price > 0 {
                        let epoch = (q.effectiveTimestamp ?? 0) > 0 ? q.effectiveTimestamp : q.timestamp
                        let ts = epoch.flatMap { $0 > 0 ? VicuProtoJSON.formatTimestamp(Date(timeIntervalSince1970: TimeInterval($0))) : nil }
                        emitTrade(symbol: symbol, price: price, timestamp: ts)
                    }
                }
            default:
                break
            }
        }
    }

    private func sendFrame(_ frame: OutboundFrame, on wsTask: URLSessionWebSocketTask) async {
        guard let data = try? JSONEncoder().encode(frame),
              let text = String(data: data, encoding: .utf8)
        else {
            return
        }
        try? await wsTask.send(.string(text))
    }

    private func emitTrade(symbol: String, price: Double, timestamp: String?) {
        let matchingObservers: [AnyObserver<AssetRealtimeEvent>] = lock.withLock {
            subscribers.values.filter { $0.symbol == symbol }.map(\.observer)
        }
        guard !matchingObservers.isEmpty else { return }
        let trade = AlpacaRealtimeTrade(
            symbol: symbol,
            price: price,
            size: nil,
            exchange: nil,
            timestamp: timestamp,
            conditions: nil,
            tape: nil
        )
        for observer in matchingObservers {
            observer.onNext(.trade(trade))
        }
    }

    private func broadcast(_ event: AssetRealtimeEvent) {
        let allObservers: [AnyObserver<AssetRealtimeEvent>] = lock.withLock {
            subscribers.values.map(\.observer)
        }
        for observer in allObservers {
            observer.onNext(event)
        }
    }

    private func startDepthPollLoop() {
        let generation: Int = lock.withLock {
            depthGeneration += 1
            return depthGeneration
        }

        let task = Task { [weak self] in
            guard let self else { return }
            await self.runDepthPollLoop(generation: generation)
        }

        lock.withLock {
            depthPollTask?.cancel()
            depthPollTask = task
        }
    }

    private func runDepthPollLoop(generation: Int) async {
        while !Task.isCancelled {
            let wantedSymbols: [String] = lock.withLock {
                guard depthGeneration == generation else {
                    return []
                }
                return Array(Set(subscribers.values.filter(\.includeDepth).map(\.symbol))).sorted()
            }

            guard !wantedSymbols.isEmpty else {
                lock.withLock {
                    if depthGeneration == generation {
                        depthPollTask = nil
                    }
                }
                return
            }

            for symbol in wantedSymbols {
                let stillActive = lock.withLock {
                    depthGeneration == generation &&
                        subscribers.values.contains { $0.symbol == symbol && $0.includeDepth }
                }
                guard stillActive, !Task.isCancelled else {
                    break
                }

                do {
                    let response: VicuDepthResponseDTO = try await connect.post(
                        path: APIPaths.VicuServer.Market.getDepth,
                        body: VicuSingleSymbolRequestDTO(symbol: symbol),
                        auth: .requiredAppSession
                    )
                    let timestamp = VicuProtoJSON.formatTimestamp(connect.signer.clock.serverNow())
                    if let stockQuote = response.toBestStockQuote(symbol: symbol, timestamp: timestamp) {
                        emitDepthQuoteIfChanged(symbol: symbol, quote: stockQuote, generation: generation)
                    }
                } catch VicuServerError.unauthenticatedSession {
                    lock.withLock {
                        if depthGeneration == generation {
                            depthPollTask = nil
                        }
                    }
                    return
                } catch where error.isRequestCancellation {
                    return
                } catch {
                    continue
                }
            }

            try? await Task.sleep(nanoseconds: depthPollIntervalNanoseconds)
        }
    }

    private func emitDepthQuoteIfChanged(
        symbol: String,
        quote: AlpacaStockQuote,
        generation: Int
    ) {
        let signature = DepthSignature(
            askPrice: quote.askPrice,
            askSize: quote.askSize,
            bidPrice: quote.bidPrice,
            bidSize: quote.bidSize
        )
        let realtimeQuote = AlpacaRealtimeQuote(
            symbol: symbol,
            askExchange: quote.askExchange,
            askPrice: quote.askPrice,
            askSize: quote.askSize,
            bidExchange: quote.bidExchange,
            bidPrice: quote.bidPrice,
            bidSize: quote.bidSize,
            conditions: quote.conditions,
            timestamp: quote.timestamp,
            tape: quote.tape
        )

        let matchingObservers: [AnyObserver<AssetRealtimeEvent>] = lock.withLock {
            guard depthGeneration == generation,
                  subscribers.values.contains(where: { $0.symbol == symbol && $0.includeDepth }),
                  lastDepthBySymbol[symbol]?.signature != signature
            else {
                return []
            }
            lastDepthBySymbol[symbol] = (signature, realtimeQuote)
            return subscribers.values.filter { $0.symbol == symbol }.map(\.observer)
        }

        for observer in matchingObservers {
            observer.onNext(.quote(realtimeQuote))
        }
    }
}
