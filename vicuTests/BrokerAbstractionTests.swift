import Foundation
import XCTest
@testable import vicu

final class BrokerAbstractionTests: XCTestCase {
    // MARK: - 1. AccountContextResolver Routing & Anti-Cross-Account Rules

    func testAccountContextResolverDirectHybridMismatchAndPureOAuth() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let directCreds = AlpacaCredentials(
            keyID: "PKTEST12345678",
            secretKey: "SKTESTSECRET",
            environment: .paper
        )

        let identityPaperA = VicuLinkedIdentity(
            id: "id-paper-a",
            provider: "alpaca",
            subject: "alpaca-acct-uuid-111",
            env: "paper",
            label: "Alpaca paper ••1111",
            createdAt: now.addingTimeInterval(-3600),
            lastLoginAt: now.addingTimeInterval(-600),
            oauthConnected: true
        )
        let identityPaperB = VicuLinkedIdentity(
            id: "id-paper-b",
            provider: "alpaca",
            subject: "alpaca-acct-uuid-222",
            env: "paper",
            label: "Alpaca paper ••2222",
            createdAt: now.addingTimeInterval(-1800),
            lastLoginAt: now,
            oauthConnected: true
        )

        let session = VicuSession(
            accessToken: "at-1",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt-1",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "user-1",
            displayName: "Trader",
            identities: [identityPaperA, identityPaperB]
        )

        // Case A: Direct + matching server OAuth subject -> Hybrid mode
        let hybrid = AccountContextResolver.resolve(
            environment: .paper,
            directCredentials: directCreds,
            localAlpacaAccountID: "ALPACA-ACCT-UUID-111",
            session: session,
            preferredIdentityID: nil
        )
        XCTAssertEqual(hybrid.context?.route, .direct(directCreds))
        XCTAssertEqual(hybrid.context?.serverOAuthIdentityID, "id-paper-a")
        XCTAssertEqual(hybrid.context?.modeKind, .hybrid)
        XCTAssertNil(hybrid.mismatchedServerIdentity)
        // Cache scope in Direct/Hybrid must remain identical to legacy AppPageCacheKeys.scope(credentials:)
        XCTAssertEqual(hybrid.context?.cacheScopeID, AppPageCacheKeys.scope(credentials: directCreds))

        // Case B: Direct + non-matching server OAuth subject -> Direct-only + mismatch flagged!
        let mismatch = AccountContextResolver.resolve(
            environment: .paper,
            directCredentials: directCreds,
            localAlpacaAccountID: "alpaca-acct-uuid-999",
            session: session,
            preferredIdentityID: nil
        )
        XCTAssertEqual(mismatch.context?.route, .direct(directCreds))
        XCTAssertNil(mismatch.context?.serverOAuthIdentityID)
        XCTAssertEqual(mismatch.context?.modeKind, .directOnly)
        XCTAssertNotNil(mismatch.mismatchedServerIdentity)

        // Case C: Pure OAuth mode with multi-Paper preferred identity selection
        let pureDefault = AccountContextResolver.resolve(
            environment: .paper,
            directCredentials: nil,
            localAlpacaAccountID: nil,
            session: session,
            preferredIdentityID: nil
        )
        // Most recent `lastLoginAt` wins by default (`identityPaperB`)
        XCTAssertEqual(
            pureDefault.context?.route,
            .vicuManaged(provider: .alpaca, identityID: "id-paper-b", alpacaAccountID: "alpaca-acct-uuid-222")
        )

        let purePreferred = AccountContextResolver.resolve(
            environment: .paper,
            directCredentials: nil,
            localAlpacaAccountID: nil,
            session: session,
            preferredIdentityID: "id-paper-a"
        )
        XCTAssertEqual(
            purePreferred.context?.route,
            .vicuManaged(provider: .alpaca, identityID: "id-paper-a", alpacaAccountID: "alpaca-acct-uuid-111")
        )
        XCTAssertNotEqual(pureDefault.context?.cacheScopeID, purePreferred.context?.cacheScopeID)

        // Case D: Expired OAuth grant -> nil active context + expiredServerIdentity surfaced
        var expiredIdentity = identityPaperA
        expiredIdentity.oauthConnected = false
        var expiredSession = session
        expiredSession.identities = [expiredIdentity]

        let expired = AccountContextResolver.resolve(
            environment: .paper,
            directCredentials: nil,
            localAlpacaAccountID: nil,
            session: expiredSession,
            preferredIdentityID: nil
        )
        XCTAssertNil(expired.context)
        XCTAssertEqual(expired.expiredServerIdentity?.id, "id-paper-a")
    }

    // MARK: - 2. TradingService Decimal Precision, Protobuf `oneof size`, & Error Reasons

    func testPlaceOrderOneOfSizeAndTradingErrorReasons() async throws {
        let target = VicuAccountTargetDTO(provider: .alpaca, environment: .paper, identityID: "id-1")

        var qtyDraft = OrderDraft()
        qtyDraft.symbol = "AAPL"
        qtyDraft.side = .buy
        qtyDraft.orderType = .market
        qtyDraft.quantityText = "12.345678"

        let qtyDTO = try PlaceOrderRequestDTO(target: target, payload: try qtyDraft.requestPayload(clientOrderID: "cid-1"))
        let qtyJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(qtyDTO)) as? [String: Any]
        XCTAssertEqual(qtyJSON?["qty"] as? String, "12.345678")
        XCTAssertNil(qtyJSON?["notional"], "Protobuf oneof size must never emit notional when qty is set")

        var notionalDraft = OrderDraft()
        notionalDraft.symbol = "NVDA"
        notionalDraft.side = .buy
        notionalDraft.orderType = .market
        notionalDraft.notionalText = "250.55"

        let notionalDTO = try PlaceOrderRequestDTO(target: target, payload: try notionalDraft.requestPayload(clientOrderID: nil))
        let notionalJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(notionalDTO)) as? [String: Any]
        XCTAssertEqual(notionalJSON?["notional"] as? String, "250.55")
        XCTAssertNil(notionalJSON?["qty"], "Protobuf oneof size must never emit qty when notional is set")

        // Verify exact Decimal string preservation in VicuTradingAccountDTO
        let accountJSON = Data("""
        {
          "account": {
            "id": "acct-uuid-1",
            "accountNumber": "PA123456",
            "status": "ACTIVE",
            "currency": "USD",
            "cash": "98765.432109",
            "buyingPower": "197530.864218",
            "equity": "100000.000001",
            "portfolioValue": "not-a-decimal"
          }
        }
        """.utf8)
        let decodedAccount = try JSONDecoder().decode(GetAccountResponseDTO.self, from: accountJSON).account?.toAlpacaAccount()
        XCTAssertEqual(decodedAccount?.cash, "98765.432109")
        XCTAssertEqual(decodedAccount?.buyingPower, "197530.864218")
        XCTAssertEqual(decodedAccount?.equity, "100000.000001")
        XCTAssertNil(decodedAccount?.portfolioValue, "Invalid non-decimal strings must be sanitized to nil")

        // Verify BROKER_OAUTH_EXPIRED marks identity disconnected while BROKER_REJECTED preserves OAuth state
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let clock = VicuSigningClock(nowProvider: { now })
        let signer = VicuRequestSigner(keyStore: keyStore, clock: clock)

        let sessionStore = InMemoryVicuSessionStore(
            initialSession: VicuSession(
                accessToken: "valid-token",
                accessExpiresAt: now.addingTimeInterval(600),
                refreshToken: "valid-refresh",
                refreshExpiresAt: now.addingTimeInterval(86_400),
                userID: "u-1",
                displayName: "User",
                identities: [
                    VicuLinkedIdentity(
                        id: "id-paper-1",
                        provider: "alpaca",
                        subject: "sub-1",
                        env: "paper",
                        label: "Paper ••0001",
                        createdAt: now,
                        lastLoginAt: now,
                        oauthConnected: true
                    )
                ]
            )
        )

        let transport = MockConnectHTTPTransport()
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            baseURL: URL(string: "https://api.vicu.trading")!
        )
        let connect = VicuConnectTransport(
            baseURL: URL(string: "https://api.vicu.trading")!,
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let tradingClient = VicuTradingClient(connect: connect, sessionCoordinator: coordinator)

        // 1) BROKER_REJECTED -> throws .brokerRejected, keeps oauthConnected == true
        await transport.enqueueConnectError(
            statusCode: 400,
            code: "failed_precondition",
            message: "insufficient buying power",
            reason: "BROKER_REJECTED"
        )
        do {
            _ = try await tradingClient.getAccount(
                target: VicuAccountTargetDTO(provider: .alpaca, environment: .paper, identityID: "id-paper-1")
            )
            XCTFail("Expected BrokerError.brokerRejected")
        } catch let error as BrokerError {
            XCTAssertEqual(error, .brokerRejected(message: "insufficient buying power"))
        }
        XCTAssertEqual(try sessionStore.load()?.identities.first?.oauthConnected, true)

        // 2) BROKER_OAUTH_EXPIRED -> throws .oauthReconnectRequired AND marks oauthConnected = false
        await transport.enqueueConnectError(
            statusCode: 400,
            code: "failed_precondition",
            message: "oauth token expired",
            reason: "BROKER_OAUTH_EXPIRED"
        )
        do {
            _ = try await tradingClient.getAccount(
                target: VicuAccountTargetDTO(provider: .alpaca, environment: .paper, identityID: "id-paper-1")
            )
            XCTFail("Expected BrokerError.oauthReconnectRequired")
        } catch let error as BrokerError {
            XCTAssertEqual(
                error,
                .oauthReconnectRequired(environment: .paper, identityID: "id-paper-1", reason: .brokerOAuthExpired)
            )
        }
        XCTAssertEqual(try sessionStore.load()?.identities.first?.oauthConnected, false)
    }

    // MARK: - 3. Single-Flight Token Refresh & `SESSION_ENDED` Key/Session Wipe

    func testSingleFlightTokenRefreshAndSessionEndedCleanup() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let clock = VicuSigningClock(nowProvider: { now })
        let signer = VicuRequestSigner(keyStore: keyStore, clock: clock)

        // Expiring in 15s (< 60s threshold) -> triggers refresh
        let initialSession = VicuSession(
            accessToken: "expiring-access",
            accessExpiresAt: now.addingTimeInterval(15),
            refreshToken: "initial-refresh",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "u-1",
            displayName: "User",
            identities: []
        )
        let sessionStore = InMemoryVicuSessionStore(initialSession: initialSession)
        let transport = MockConnectHTTPTransport(refreshDelayNanoseconds: 60_000_000)
        await transport.enqueueJSON(
            statusCode: 200,
            json: """
            {
              "tokens": {
                "accessToken": "fresh-access-token",
                "accessExpiresAt": "2023-11-14T22:25:00Z",
                "refreshToken": "rotated-refresh-token",
                "refreshExpiresAt": "2023-12-14T22:13:20Z"
              }
            }
            """
        )

        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            baseURL: URL(string: "https://api.vicu.trading")!
        )

        async let t1 = coordinator.validAccessToken()
        async let t2 = coordinator.validAccessToken()
        async let t3 = coordinator.validAccessToken()
        let tokens = try await [t1, t2, t3]

        XCTAssertEqual(tokens, ["fresh-access-token", "fresh-access-token", "fresh-access-token"])
        let refreshCalls = await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Auth.refresh)
        XCTAssertEqual(refreshCalls, 1, "Concurrent callers must share a single in-flight Refresh RPC")
        XCTAssertEqual(try sessionStore.load()?.refreshToken, "rotated-refresh-token")

        // Now simulate SESSION_ENDED on a subsequent RPC -> must wipe BOTH VicuSessionStore and DeviceKeyStoring
        let connect = VicuConnectTransport(
            baseURL: URL(string: "https://api.vicu.trading")!,
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator
        )
        await transport.enqueueConnectError(
            statusCode: 401,
            code: "unauthenticated",
            message: "session revoked",
            reason: "SESSION_ENDED"
        )

        struct DummyEmpty: Encodable, Decodable, Sendable {}
        do {
            let _: DummyEmpty = try await connect.post(
                path: APIPaths.VicuServer.Auth.getMe,
                body: DummyEmpty(),
                auth: .requiredAppSession
            )
            XCTFail("Expected unauthenticatedSession")
        } catch let error as VicuServerError {
            XCTAssertEqual(error, .unauthenticatedSession)
        }

        XCTAssertNil(try sessionStore.load(), "SESSION_ENDED must wipe VicuSessionStore")
        XCTAssertNil(try keyStore.loadSigningKey(), "SESSION_ENDED must wipe DeviceKeyStoring")
    }

    // MARK: - 4. Local Watchlist Isolation & OAuth Callback / Upgrade Mismatch Protection

    @MainActor
    func testLocalWatchlistIsolationAndUpgradeMismatchProtection() async throws {
        let configStore = MemoryAppConfigurationStore()
        let alpaca = AlpacaClient()
        let markets = MarketsService(
            alpaca: alpaca,
            vicuMarket: StubVicuMarketService()
        )
        let watchlists = WatchlistsService(
            alpaca: alpaca,
            markets: markets,
            configurationStore: configStore
        )

        let contextPaper1 = ActiveAccountContext(
            environment: .paper,
            route: .vicuManaged(provider: .alpaca, identityID: "id-1", alpacaAccountID: "acct-paper-1"),
            serverOAuthIdentityID: "id-1",
            displayLabel: "••0001"
        )
        let contextPaper2 = ActiveAccountContext(
            environment: .paper,
            route: .vicuManaged(provider: .alpaca, identityID: "id-2", alpacaAccountID: "acct-paper-2"),
            serverOAuthIdentityID: "id-2",
            displayLabel: "••0002"
        )

        let created = try await watchlists.createWatchlist(name: "Tech", symbols: ["nvda", "aapl"], context: contextPaper1)
        let list1 = try await watchlists.fetchWatchlists(context: contextPaper1)
        let list2 = try await watchlists.fetchWatchlists(context: contextPaper2)

        XCTAssertEqual(list1.count, 1)
        XCTAssertEqual(list1.first?.id, created.id)
        XCTAssertEqual(list1.first?.symbols, ["NVDA", "AAPL"])
        XCTAssertTrue(list2.isEmpty, "Separate managed Paper accounts must not share local watchlists")

        // Verify OAuth callback URL parsing
        let deniedURL = URL(string: "vicu://oauth/alpaca/callback?error=access_denied&state=s1")!
        XCTAssertEqual(try AlpacaOAuthCoordinator.parseCallbackURL(deniedURL, expectedState: "s1"), .cancelled)

        let mismatchStateURL = URL(string: "vicu://oauth/alpaca/callback?code=abc&state=wrong")!
        XCTAssertThrowsError(try AlpacaOAuthCoordinator.parseCallbackURL(mismatchStateURL, expectedState: "s1")) { error in
            XCTAssertEqual(error as? AlpacaOAuthError, .stateMismatch)
        }

        let validURL = URL(string: "vicu://oauth/alpaca/callback?code=auth-code-99&state=s1")!
        XCTAssertEqual(
            try AlpacaOAuthCoordinator.parseCallbackURL(validURL, expectedState: "s1"),
            .authorized(code: "auth-code-99", state: "s1")
        )

        // Verify AppModel anti-cross-account check during direct-to-OAuth upgrade
        let now = Date()
        let stubAuth = StubVicuAuthService(
            returnedSession: VicuSession(
                accessToken: "at",
                accessExpiresAt: now.addingTimeInterval(600),
                refreshToken: "rt",
                refreshExpiresAt: now.addingTimeInterval(86_400),
                userID: "u-1",
                displayName: "Trader",
                identities: [
                    VicuLinkedIdentity(
                        id: "id-wrong",
                        provider: "alpaca",
                        subject: "WRONG-ALPACA-UUID",
                        env: "live",
                        label: "Alpaca live ••9999",
                        createdAt: now,
                        lastLoginAt: now,
                        oauthConnected: true
                    )
                ]
            )
        )
        let stubOAuth = StubOAuthCoordinator(result: .authorized(code: "c1", state: "state-1"))
        let services = AppServices(
            alpaca: alpaca,
            vicuAuth: stubAuth,
            oauthCoordinator: stubOAuth,
            credentialStore: InMemoryTestCredentialStore(),
            configurationStore: configStore,
            pageCache: MemoryPageCacheStore()
        )
        let app = AppModel(services: services)
        app.environment = .live
        app.credentials = AlpacaCredentials(keyID: "AKLIVE1234", secretKey: "SKLIVE", environment: .live)
        app.recordVerifiedDirectAccountID("EXPECTED-ALPACA-UUID", for: .live)

        app.presentOAuthUpgradeSheet(reason: .upgradeFromDirect)
        let prompt = try XCTUnwrap(app.oauthUpgradePrompt)
        let result = await app.authorizeOAuthForUpgradePrompt(prompt)

        if case .failure = result {
            // Expected failure due to subject != EXPECTED-ALPACA-UUID
        } else {
            XCTFail("Expected mismatch failure when OAuth subject differs from local AlpacaAccount.id")
        }
        XCTAssertFalse(app.isCurrentAccountOAuthAuthorized)
        XCTAssertEqual(app.oauthUpgradePrompt?.reason, .accountMismatch)
    }

    // MARK: - 5. Review fixes: no silent account fallback, fail-closed managed orders

    func testResolverWithoutImplicitFallbackRequiresPreferredIdentity() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let identity = VicuLinkedIdentity(
            id: "id-paper-b",
            provider: "alpaca",
            subject: "alpaca-acct-uuid-222",
            env: "paper",
            label: "Alpaca paper ••2222",
            createdAt: now,
            lastLoginAt: now,
            oauthConnected: true
        )
        let session = VicuSession(
            accessToken: "at",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "u",
            displayName: "Trader",
            identities: [identity]
        )

        let locked = AccountContextResolver.resolve(
            environment: .paper,
            directCredentials: nil,
            localAlpacaAccountID: nil,
            session: session,
            preferredIdentityID: nil,
            allowsImplicitIdentityFallback: false
        )
        XCTAssertNil(locked.context, "After removing an unmatched key, no other account may be picked implicitly")

        let chosen = AccountContextResolver.resolve(
            environment: .paper,
            directCredentials: nil,
            localAlpacaAccountID: nil,
            session: session,
            preferredIdentityID: "id-paper-b",
            allowsImplicitIdentityFallback: false
        )
        XCTAssertEqual(chosen.context?.serverOAuthIdentityID, "id-paper-b")
    }

    func testManagedPlaceOrderRefusesBracketLegsAndMalformedPrices() {
        let target = VicuAccountTargetDTO(provider: .alpaca, environment: .paper, identityID: "id-1")

        func payload(
            limitPrice: String? = "100.50",
            orderClass: String? = nil,
            takeProfit: AlpacaTakeProfitRequest? = nil
        ) -> AlpacaOrderRequest {
            AlpacaOrderRequest(
                symbol: "AAPL",
                qty: "1",
                notional: nil,
                side: "buy",
                type: "limit",
                position_intent: nil,
                time_in_force: "day",
                limit_price: limitPrice,
                stop_price: nil,
                trail_price: nil,
                trail_percent: nil,
                extended_hours: nil,
                client_order_id: nil,
                order_class: orderClass,
                take_profit: takeProfit,
                stop_loss: nil
            )
        }

        XCTAssertNoThrow(try PlaceOrderRequestDTO(target: target, payload: payload()))
        XCTAssertThrowsError(try PlaceOrderRequestDTO(
            target: target,
            payload: payload(orderClass: "bracket", takeProfit: AlpacaTakeProfitRequest(limit_price: "120"))
        ))
        XCTAssertThrowsError(try PlaceOrderRequestDTO(target: target, payload: payload(limitPrice: "1,23")))
        XCTAssertThrowsError(try PlaceOrderRequestDTO(target: target, payload: payload(limitPrice: "12abc")))
    }

    // MARK: - 6. VicuMarketClient Error Propagation & Partial Detail Fallback

    func testVicuMarketClientErrorPropagationAndPartialDetailFallback() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let clock = VicuSigningClock(nowProvider: { now })
        let signer = VicuRequestSigner(keyStore: keyStore, clock: clock)
        let sessionStore = InMemoryVicuSessionStore(
            initialSession: VicuSession(
                accessToken: "valid-token",
                accessExpiresAt: now.addingTimeInterval(600),
                refreshToken: "valid-refresh",
                refreshExpiresAt: now.addingTimeInterval(86_400),
                userID: "u-1",
                displayName: "User",
                identities: []
            )
        )

        let transport = PathRoutedConnectTransport()
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            baseURL: URL(string: "https://api.vicu.trading")!
        )
        let connect = VicuConnectTransport(
            baseURL: URL(string: "https://api.vicu.trading")!,
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let marketClient = VicuMarketClient(connect: connect)

        // 1) Market overview must surface server errors instead of silently rendering "--".
        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getQuotes,
            statusCode: 400,
            json: #"{"code":"failed_precondition","message":"market data is not configured"}"#
        )
        do {
            _ = try await marketClient.fetchMarketOverview()
            XCTFail("Expected fetchMarketOverview to throw when GetQuotes fails")
        } catch let error as VicuServerError {
            XCTAssertEqual(error.statusCode, 400)
        }

        // 2) Asset detail degrades gracefully when GetQuotes succeeds but GetCandlesticks fails.
        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getStaticInfo,
            statusCode: 200,
            json: #"{"infos":[{"symbol":"SPY","nameEn":"SPDR S&P 500 ETF Trust","exchange":"ARCA"}]}"#
        )
        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getQuotes,
            statusCode: 200,
            json: #"{"quotes":[{"symbol":"SPY","lastDone":602.5,"prevClose":598.0}]}"#
        )
        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getCandlesticks,
            statusCode: 503,
            json: #"{"code":"unavailable","message":"candlesticks unavailable"}"#
        )

        let partial = try await marketClient.fetchAssetDetail(symbol: "SPY", range: .oneDay, feed: .iex)
        XCTAssertEqual(partial.asset.symbol, "SPY")
        XCTAssertEqual(partial.stockSnapshot?.latestTrade?.price, 602.5)
        XCTAssertTrue(partial.bars.isEmpty)

        // 3) Asset detail throws when both GetQuotes and GetCandlesticks fail.
        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getQuotes,
            statusCode: 503,
            json: #"{"code":"unavailable","message":"quotes unavailable"}"#
        )
        do {
            _ = try await marketClient.fetchAssetDetail(symbol: "SPY", range: .oneDay, feed: .iex)
            XCTFail("Expected fetchAssetDetail to throw when both quotes and candlesticks fail")
        } catch let error as VicuServerError {
            XCTAssertEqual(error.statusCode, 503)
        }

        // 4) An empty-but-successful bars response (pre-open, holiday) is not a failure,
        //    even when GetQuotes fails: the page still renders asset metadata.
        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getCandlesticks,
            statusCode: 200,
            json: #"{"candlesticks":[]}"#
        )
        let emptyBars = try await marketClient.fetchAssetDetail(symbol: "SPY", range: .oneDay, feed: .iex)
        XCTAssertEqual(emptyBars.asset.symbol, "SPY")
        XCTAssertNil(emptyBars.stockSnapshot)
        XCTAssertTrue(emptyBars.bars.isEmpty)

        // 5) Most-active discovery keeps the curated list when GetQuotes fails.
        let mostActive = try await marketClient.fetchMostActiveMarketSymbols(top: 5, sort: .volume)
        XCTAssertEqual(mostActive.count, 5)
        XCTAssertTrue(mostActive.allSatisfy { $0.price == nil })
    }
}

private actor PathRoutedConnectTransport: APITransport {
    struct Response {
        let statusCode: Int
        let data: Data
    }

    private var routes: [String: Response] = [:]

    func setResponse(forPathSuffix suffix: String, statusCode: Int, json: String) {
        routes[suffix] = Response(statusCode: statusCode, data: Data(json.utf8))
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let url = request.url ?? URL(string: "https://api.vicu.trading")!
        let matched = routes.first { url.path.hasSuffix($0.key) }?.value
            ?? Response(statusCode: 200, data: Data("{}".utf8))
        let response = HTTPURLResponse(
            url: url,
            statusCode: matched.statusCode,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        )!
        return (matched.data, response)
    }
}

// MARK: - Test Doubles

private actor MockConnectHTTPTransport: APITransport {
    struct QueuedResponse {
        let statusCode: Int
        let data: Data
    }

    private let refreshDelayNanoseconds: UInt64
    private var queue: [QueuedResponse] = []
    private var requestedURLs: [URL] = []

    init(refreshDelayNanoseconds: UInt64 = 0) {
        self.refreshDelayNanoseconds = refreshDelayNanoseconds
    }

    func enqueueJSON(statusCode: Int, json: String) {
        queue.append(QueuedResponse(statusCode: statusCode, data: Data(json.utf8)))
    }

    func enqueueConnectError(statusCode: Int, code: String, message: String, reason: String) {
        let payload = """
        {
          "code": "\(code)",
          "message": "\(message)",
          "details": [
            {
              "type": "google.rpc.ErrorInfo",
              "debug": {
                "reason": "\(reason)",
                "domain": "vicu.trading"
              }
            }
          ]
        }
        """
        queue.append(QueuedResponse(statusCode: statusCode, data: Data(payload.utf8)))
    }

    func requestCount(forPathSuffix suffix: String) -> Int {
        requestedURLs.filter { $0.path.hasSuffix(suffix) }.count
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        if let url = request.url {
            requestedURLs.append(url)
            if refreshDelayNanoseconds > 0, url.path.hasSuffix(APIPaths.VicuServer.Auth.refresh) {
                try? await Task.sleep(nanoseconds: refreshDelayNanoseconds)
            }
        }
        let next = queue.isEmpty
            ? QueuedResponse(statusCode: 500, data: Data("{}".utf8))
            : queue.removeFirst()
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "https://api.vicu.trading")!,
            statusCode: next.statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        return (next.data, response)
    }
}

private struct StubVicuMarketService: VicuMarketServicing {
    func fetchMarketOverview() async throws -> MarketOverview {
        let schedule = VicuMarketClient.synthesizedMarketSchedule()
        return MarketOverview(
            clock: schedule.clock,
            calendar: schedule.calendar,
            overnightCalendar: [],
            indexQuotes: [],
            gainers: [],
            losers: [],
            mostActive: []
        )
    }
    func fetchMarketIndexQuotes() async throws -> [MarketIndexQuote] { [] }
    func fetchAssets(assetClass: String?) async throws -> [AlpacaAsset] { [] }
    func fetchAsset(symbolOrAssetID: String) async throws -> AlpacaAsset {
        AlpacaAsset(
            id: symbolOrAssetID,
            assetClass: "us_equity",
            exchange: "NASDAQ",
            symbol: symbolOrAssetID,
            name: symbolOrAssetID,
            status: "active",
            tradable: true,
            marginable: true,
            maintenanceMarginRequirement: nil,
            marginRequirementLong: nil,
            marginRequirementShort: nil,
            shortable: true,
            easyToBorrow: true,
            borrowStatus: nil,
            fractionable: true,
            attributes: nil
        )
    }
    func fetchAssetDetail(symbol: String, range: AssetChartRange, feed: AlpacaMarketDataFeed) async throws -> AssetDetailSnapshot {
        throw APIClientError.emptyResponse
    }
    func fetchStockSnapshot(symbol: String) async throws -> AlpacaStockSnapshot? { nil }
    func fetchCurrentStockSnapshot(symbol: String, feed: AlpacaMarketDataFeed) async throws -> AlpacaResolvedStockSnapshot {
        AlpacaResolvedStockSnapshot(snapshot: nil, feed: feed, activeSession: nil, latestBar: nil)
    }
    func fetchLatestStockBar(symbol: String) async throws -> AlpacaMarketBar? { nil }
    func fetchHistoricalStockQuotes(symbol: String, limit: Int) async throws -> AlpacaStockQuotesPage {
        AlpacaStockQuotesPage(quotes: [], nextPageToken: nil)
    }
    func fetchOptionChain(symbol: String, type: AlpacaOptionContractType?, expirationDate: String?, limit: Int, pageToken: String?) async throws -> AlpacaOptionChainPage {
        AlpacaOptionChainPage(snapshots: [], nextPageToken: nil)
    }
    func fetchOptionSnapshots(symbols: [String], limit: Int) async throws -> AlpacaOptionSnapshotsPage {
        AlpacaOptionSnapshotsPage(snapshots: [], nextPageToken: nil)
    }
    func fetchLatestOptionTrades(symbols: [String]) async throws -> [String: AlpacaOptionTrade] { [:] }
    func fetchOptionExpirations(symbol: String) async throws -> [String] { [] }
    func fetchOptionContracts(symbol: String, expirationDateGTE: String?, expirationDateLTE: String?) async throws -> AlpacaOptionContractsPage {
        AlpacaOptionContractsPage(contracts: [], nextPageToken: nil)
    }
    func fetchMarketSymbols(symbols: [String]) async throws -> [MarketActiveSymbol] { [] }
    func fetchMostActiveMarketSymbols(top: Int, sort: MarketMostActiveSort) async throws -> [MarketActiveSymbol] { [] }
}

private struct StubVicuAuthService: VicuAuthServicing {
    let returnedSession: VicuSession

    func startAlpacaOAuth(environment: TradeEnvironment) async throws -> AlpacaOAuthStartChallenge {
        AlpacaOAuthStartChallenge(
            authorizeURL: URL(string: "https://app.alpaca.markets/oauth/authorize?state=state-1")!,
            state: "state-1"
        )
    }
    func loginWithAlpacaOAuth(code: String, state: String, deviceName: String) async throws -> VicuSession {
        returnedSession
    }
    func startLinkAlpacaOAuth(environment: TradeEnvironment) async throws -> AlpacaOAuthStartChallenge {
        AlpacaOAuthStartChallenge(
            authorizeURL: URL(string: "https://app.alpaca.markets/oauth/authorize?state=state-1")!,
            state: "state-1"
        )
    }
    func linkAlpacaOAuth(code: String, state: String) async throws -> VicuSession {
        returnedSession
    }
    func fetchCurrentUser() async throws -> VicuSession { returnedSession }
    func unlinkIdentity(identityID: String) async throws -> VicuSession { returnedSession }
    func deleteAccount() async throws {}
    func logout() async {}
}

@MainActor
private final class StubOAuthCoordinator: AlpacaOAuthCoordinating {
    let result: AlpacaOAuthWebResult
    init(result: AlpacaOAuthWebResult) { self.result = result }
    func authenticate(authorizeURL: URL, expectedState: String) async throws -> AlpacaOAuthWebResult {
        result
    }
}

private final class InMemoryTestCredentialStore: CredentialStore, @unchecked Sendable {
    private var storage: [TradeEnvironment: AlpacaCredentials] = [:]
    func load(environment: TradeEnvironment) throws -> AlpacaCredentials? { storage[environment] }
    func save(_ credentials: AlpacaCredentials) throws { storage[credentials.environment] = credentials }
    func delete(environment: TradeEnvironment) throws { storage.removeValue(forKey: environment) }
}
