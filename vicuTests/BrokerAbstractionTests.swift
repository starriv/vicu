import Foundation
import RxSwift
import Security
import SwiftUI
import XCTest
@testable import vicu

final class BrokerAbstractionTests: XCTestCase {
    func testLongbridgeIdentityBecomesTheActiveLiveAccount() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let longbridge = VicuLinkedIdentity(
            id: "id-lb", provider: "longbridge", subject: "H10000001", env: "live", label: "Longbridge ••0001",
            createdAt: now.addingTimeInterval(-600), lastLoginAt: now, oauthConnected: true
        )
        let alpacaLive = VicuLinkedIdentity(
            id: "id-alp-live", provider: "alpaca", subject: "alpaca-live-1", env: "live", label: "Alpaca live ••9876",
            createdAt: now.addingTimeInterval(-3600), lastLoginAt: now.addingTimeInterval(-1200), oauthConnected: true
        )
        let apple = VicuLinkedIdentity(
            id: "id-apple", provider: "apple", subject: "apple-1", env: "", label: "",
            createdAt: now, lastLoginAt: now.addingTimeInterval(60), oauthConnected: false
        )
        let session = VicuSession(
            accessToken: "at", accessExpiresAt: now.addingTimeInterval(600), refreshToken: "rt",
            refreshExpiresAt: now.addingTimeInterval(86_400), userID: "user-1", displayName: "Trader",
            identities: [alpacaLive, longbridge, apple]
        )

        XCTAssertEqual(longbridge.brokerProvider, .longbridge)
        XCTAssertNil(apple.brokerProvider)
        XCTAssertEqual(longbridge.accountIDLabel, "••0001")
        XCTAssertEqual(session.brokerIdentities(for: .live).map(\.id), ["id-lb", "id-alp-live"])

        let chosen = AccountContextResolver.resolve(environment: .live, session: session)
        XCTAssertEqual(chosen.context?.identityID, "id-lb")
        XCTAssertEqual(chosen.context?.brokerAccountID, "H10000001")
        XCTAssertEqual(chosen.context?.brokerProvider, .longbridge)

        var alpacaSession = session
        alpacaSession.identities = [alpacaLive]
        let alpacaChosen = AccountContextResolver.resolve(environment: .live, session: alpacaSession)
        XCTAssertEqual(alpacaChosen.context?.brokerProvider, .alpaca)

        let paper = AccountContextResolver.resolve(environment: .paper, session: session)
        XCTAssertNil(paper.context)

        XCTAssertNotEqual(chosen.context?.cacheScopeID, alpacaChosen.context?.cacheScopeID)
    }

    func testLongbridgePaperIdentityDecidesTheEnvironment() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let longbridgePaper = VicuLinkedIdentity(
            id: "id-lb-paper", provider: "longbridge", subject: "LBPT10006416", env: "paper", label: "Longbridge ••6416",
            createdAt: now.addingTimeInterval(-600), lastLoginAt: now, oauthConnected: true
        )
        let alpacaLive = VicuLinkedIdentity(
            id: "id-alp-live", provider: "alpaca", subject: "alpaca-live-1", env: "live", label: "Alpaca live ••9876",
            createdAt: now.addingTimeInterval(-3600), lastLoginAt: now.addingTimeInterval(-1200), oauthConnected: true
        )
        let paperOnly = VicuSession(
            accessToken: "at", accessExpiresAt: now.addingTimeInterval(600), refreshToken: "rt",
            refreshExpiresAt: now.addingTimeInterval(86_400), userID: "user-1", displayName: "Trader",
            identities: [longbridgePaper]
        )
        let mixed = VicuSession(
            accessToken: "at", accessExpiresAt: now.addingTimeInterval(600), refreshToken: "rt",
            refreshExpiresAt: now.addingTimeInterval(86_400), userID: "user-1", displayName: "Trader",
            identities: [alpacaLive, longbridgePaper]
        )

        XCTAssertEqual(paperOnly.authorizedEnvironment(for: .longbridge), .paper)
        XCTAssertEqual(paperOnly.environmentHoldingBrokerAccount(preferring: .live), .paper)
        XCTAssertEqual(mixed.environmentHoldingBrokerAccount(preferring: .live), .live)
        XCTAssertEqual(mixed.authorizedEnvironment(for: .alpaca(.live)), .live)

        let disconnectedLive = VicuLinkedIdentity(
            id: "id-lb-live-expired", provider: "longbridge", subject: "H10004573", env: "live", label: "Longbridge ••4573",
            createdAt: now.addingTimeInterval(-3600), lastLoginAt: now.addingTimeInterval(600), oauthConnected: false
        )
        let mixedConnected = VicuSession(
            accessToken: "at", accessExpiresAt: now.addingTimeInterval(600), refreshToken: "rt",
            refreshExpiresAt: now.addingTimeInterval(86_400), userID: "user-1", displayName: "Trader",
            identities: [disconnectedLive, longbridgePaper]
        )
        XCTAssertEqual(mixedConnected.authorizedEnvironment(for: .longbridge), .paper)

        let context = AccountContextResolver.resolve(environment: .paper, session: paperOnly).context
        XCTAssertEqual(context?.brokerProvider, .longbridge)
        XCTAssertEqual(context?.environment, .paper)
        XCTAssertEqual(
            longbridgePaper.localizedDisplayLabel(locale: Locale(identifier: "zh-Hans")),
            "长桥证券 模拟账户 ••6416"
        )
    }

    func testBrokerOAuthTargetAndRequestTarget() {
        XCTAssertEqual(BrokerOAuthTarget.longbridge.environment, .live)
        XCTAssertEqual(BrokerOAuthTarget.longbridge.provider, .longbridge)
        XCTAssertEqual(BrokerOAuthTarget(provider: .longbridge, environment: .paper), .longbridge)
        XCTAssertEqual(BrokerOAuthTarget(provider: .alpaca, environment: .paper), .alpaca(.paper))
        XCTAssertEqual(BrokerProvider.longbridge.environments, [.live, .paper])
        XCTAssertEqual(BrokerProvider.longbridge.authorizableEnvironments, [.live])

        let target = VicuAccountTargetDTO(provider: .longbridge, environment: .live, identityID: "id-lb")
        XCTAssertEqual(target.provider, "BROKER_PROVIDER_LONGBRIDGE")
        XCTAssertEqual(target.env, "ACCOUNT_ENV_LIVE")
    }

    func testAccountContextResolverPicksLatestSignInAndSurfacesExpiredGrant() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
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

        let latest = AccountContextResolver.resolve(environment: .paper, session: session)
        XCTAssertEqual(latest.context?.identityID, "id-paper-b")
        XCTAssertEqual(latest.context?.brokerAccountID, "alpaca-acct-uuid-222")
        XCTAssertEqual(latest.context?.brokerProvider, .alpaca)

        XCTAssertNil(AccountContextResolver.resolve(environment: .paper, session: nil).context)

        var expiredIdentity = identityPaperA
        expiredIdentity.oauthConnected = false
        var expiredSession = session
        expiredSession.identities = [expiredIdentity]

        let expired = AccountContextResolver.resolve(environment: .paper, session: expiredSession)
        XCTAssertNil(expired.context)
        XCTAssertEqual(expired.expiredIdentity?.id, "id-paper-a")

        let latestExpiredSession = VicuSession(
            accessToken: "at-1",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt-1",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "user-1",
            displayName: "Trader",
            identities: [
                identityPaperA,
                VicuLinkedIdentity(
                    id: "id-paper-b",
                    provider: "alpaca",
                    subject: "alpaca-acct-uuid-222",
                    env: "paper",
                    label: "Alpaca paper ••2222",
                    createdAt: now.addingTimeInterval(-1800),
                    lastLoginAt: now,
                    oauthConnected: false
                ),
            ]
        )
        let latestExpired = AccountContextResolver.resolve(environment: .paper, session: latestExpiredSession)
        XCTAssertNil(latestExpired.context)
        XCTAssertEqual(latestExpired.expiredIdentity?.id, "id-paper-b")
    }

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

        let accountJSON = Data("""
        {
          "account": {
            "id": "acct-uuid-1",
            "accountNumber": "PA123456",
            "status": "ACTIVE",
            "cryptoStatus": "ACTIVE",
            "currency": "USD",
            "cash": "98765.432109",
            "buyingPower": "197530.864218",
            "equity": "100000.000001",
            "portfolioValue": "not-a-decimal",
            "shortingEnabled": true,
            "multiplier": "2",
            "nonMarginableBuyingPower": "98765.43",
            "tradeSuspendedByUser": true,
            "optionsBuyingPower": "50000.25",
            "optionsApprovedLevel": 2,
            "optionsTradingLevel": 2
          }
        }
        """.utf8)
        let decodedAccount = try JSONDecoder().decode(GetAccountResponseDTO.self, from: accountJSON).account?.toAlpacaAccount()
        XCTAssertEqual(decodedAccount?.cryptoStatus, "ACTIVE")
        XCTAssertEqual(decodedAccount?.cash, "98765.432109")
        XCTAssertEqual(decodedAccount?.buyingPower, "197530.864218")
        XCTAssertEqual(decodedAccount?.equity, "100000.000001")
        XCTAssertNil(decodedAccount?.portfolioValue, "Invalid non-decimal strings must be sanitized to nil")
        XCTAssertEqual(decodedAccount?.shortingEnabled, true)
        XCTAssertEqual(decodedAccount?.multiplier, "2")
        XCTAssertEqual(decodedAccount?.nonMarginableBuyingPower, "98765.43")
        XCTAssertEqual(decodedAccount?.tradeSuspendedByUser, true)
        XCTAssertEqual(decodedAccount?.optionsBuyingPower, "50000.25")
        XCTAssertEqual(decodedAccount?.optionsApprovedLevel, 2)
        XCTAssertEqual(decodedAccount?.optionsTradingLevel, 2)

        let emptyCryptoJSON = Data("""
        {
          "account": {
            "id": "acct-uuid-2",
            "cryptoStatus": "",
            "shortingEnabled": false,
            "multiplier": "",
            "nonMarginableBuyingPower": "not-a-decimal",
            "optionsBuyingPower": "bad-bp",
            "optionsApprovedLevel": 0,
            "optionsTradingLevel": 0
          }
        }
        """.utf8)
        let emptyCryptoAccount = try JSONDecoder().decode(GetAccountResponseDTO.self, from: emptyCryptoJSON).account?.toAlpacaAccount()
        XCTAssertNil(emptyCryptoAccount?.cryptoStatus)
        XCTAssertEqual(emptyCryptoAccount?.shortingEnabled, false)
        XCTAssertNil(emptyCryptoAccount?.multiplier)
        XCTAssertNil(emptyCryptoAccount?.nonMarginableBuyingPower)
        XCTAssertNil(emptyCryptoAccount?.optionsBuyingPower)
        XCTAssertEqual(emptyCryptoAccount?.optionsApprovedLevel, 0)
        XCTAssertEqual(emptyCryptoAccount?.optionsTradingLevel, 0)

        let omittedCryptoJSON = Data("""
        {
          "account": {
            "id": "acct-uuid-3"
          }
        }
        """.utf8)
        let omittedCryptoAccount = try JSONDecoder().decode(GetAccountResponseDTO.self, from: omittedCryptoJSON).account?.toAlpacaAccount()
        XCTAssertNil(omittedCryptoAccount?.cryptoStatus)
        XCTAssertEqual(omittedCryptoAccount?.shortingEnabled, false, "Proto JSON omits false booleans")
        XCTAssertNil(omittedCryptoAccount?.multiplier)
        XCTAssertNil(omittedCryptoAccount?.nonMarginableBuyingPower)
        XCTAssertEqual(omittedCryptoAccount?.tradeSuspendedByUser, false)
        XCTAssertNil(omittedCryptoAccount?.optionsBuyingPower)
        XCTAssertNil(omittedCryptoAccount?.optionsApprovedLevel)
        XCTAssertNil(omittedCryptoAccount?.optionsTradingLevel)

        XCTAssertEqual(AlpacaAccountSection.statusTint(nil), .secondary)
        XCTAssertEqual(AlpacaAccountSection.statusTint("   "), .secondary)
        XCTAssertEqual(AlpacaAccountSection.statusTint(" active "), .secondary)
        XCTAssertEqual(AlpacaAccountSection.statusTint("INACTIVE"), AppTheme.ColorToken.warning)
        XCTAssertEqual(AlpacaAccountSection.statusText(" active ", activeText: "OK"), "OK")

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

    func testSingleFlightTokenRefreshAndSessionEndedCleanup() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let clock = VicuSigningClock(nowProvider: { now })
        let signer = VicuRequestSigner(keyStore: keyStore, clock: clock)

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

    @MainActor
    func testLocalWatchlistIsolationAndBootstrapActivatesLongbridgeAccount() async throws {
        let configStore = MemoryAppConfigurationStore()
        let broker = VicuTradingBrokerAdapter(trading: RecordingWatchlistTradingSpy(), brokerage: FixedBrokerageService())
        let markets = MarketsService(
            vicuMarket: StubVicuMarketService(),
            broker: broker
        )
        let watchlists = WatchlistsService(
            markets: markets,
            configurationStore: configStore
        )

        let contextPaper1 = ActiveAccountContext(
            environment: .paper,
            brokerProvider: .alpaca,
            identityID: "id-1",
            brokerAccountID: "acct-paper-1",
            displayLabel: "••0001"
        )
        let contextPaper2 = ActiveAccountContext(
            environment: .paper,
            brokerProvider: .alpaca,
            identityID: "id-2",
            brokerAccountID: "acct-paper-2",
            displayLabel: "••0002"
        )

        let created = try await watchlists.createWatchlist(name: "Tech", symbols: ["nvda", "aapl"], context: contextPaper1)
        let list1 = try await watchlists.fetchWatchlists(context: contextPaper1)
        let list2 = try await watchlists.fetchWatchlists(context: contextPaper2)

        XCTAssertEqual(list1.count, 1)
        XCTAssertEqual(list1.first?.id, created.id)
        XCTAssertEqual(list1.first?.symbols, ["NVDA", "AAPL"])
        XCTAssertTrue(list2.isEmpty, "Separate managed Paper accounts must not share local watchlists")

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

        let now = Date()
        let longbridgeIdentity = VicuLinkedIdentity(
            id: "id-lb",
            provider: "longbridge",
            subject: "LB-MEM-1:LB-ACCT-0001",
            env: "live",
            label: "Longbridge ••0001",
            createdAt: now,
            lastLoginAt: now,
            oauthConnected: true
        )
        let alpacaIdentity = VicuLinkedIdentity(
            id: "id-alp",
            provider: "alpaca",
            subject: "ALP-UUID-1234",
            env: "paper",
            label: "Alpaca paper ••1234",
            createdAt: now,
            lastLoginAt: now,
            oauthConnected: true
        )
        let zhHans = Locale(identifier: "zh-Hans")
        let enUS = Locale(identifier: "en_US")
        XCTAssertEqual(longbridgeIdentity.localizedDisplayLabel(locale: zhHans), "长桥证券 真实账户 ••0001")
        XCTAssertEqual(longbridgeIdentity.localizedDisplayLabel(locale: enUS), "Long Bridge Live ••0001")
        XCTAssertEqual(alpacaIdentity.localizedDisplayLabel(locale: zhHans), "Alpaca Securities 模拟账户 ••1234")
        XCTAssertEqual(alpacaIdentity.localizedDisplayLabel(locale: enUS), "Alpaca Securities Paper ••1234")

        XCTAssertTrue("00700.HK".isNonUSMarketSymbol)
        XCTAssertTrue("D05.SG".isNonUSMarketSymbol)
        XCTAssertFalse("BRK.B".isNonUSMarketSymbol)
        let hkPosition = try JSONDecoder().decode(
            Holding.self,
            from: Data(#"{"symbol":"00700.HK","exchange":"HK"}"#.utf8)
        )
        XCTAssertFalse(hkPosition.isUSMarketTradable)
        let usPosition = try JSONDecoder().decode(
            Holding.self,
            from: Data(#"{"symbol":"AAPL","exchange":"NASDAQ"}"#.utf8)
        )
        XCTAssertTrue(usPosition.isUSMarketTradable)
        let hkOrder = try JSONDecoder().decode(
            AlpacaOrder.self,
            from: Data(#"{"id":"ord-hk","symbol":"00700.HK","status":"new","order_type":"limit","time_in_force":"day"}"#.utf8)
        )
        XCTAssertFalse(hkOrder.isUSMarketTradable)
        XCTAssertFalse(hkOrder.supportsCancellation)
        XCTAssertFalse(hkOrder.supportsPriceReplacement)

        let stubAuth = StubVicuAuthService(
            returnedSession: VicuSession(
                accessToken: "at",
                accessExpiresAt: now.addingTimeInterval(600),
                refreshToken: "rt",
                refreshExpiresAt: now.addingTimeInterval(86_400),
                userID: "u-1",
                displayName: "Trader",
                identities: [longbridgeIdentity]
            )
        )
        let services = AppServices.testing(
            vicuAuth: stubAuth,
            vicuTrading: RecordingWatchlistTradingSpy(),
            configurationStore: configStore
        )
        try services.vicuSessionStore.save(stubAuth.returnedSession)
        let app = AppModel(services: services)
        app.environment = .live
        await app.bootstrap()

        XCTAssertEqual(app.activeLinkedIdentity?.id, "id-lb")
        XCTAssertEqual(app.activeBrokerDisplayName(locale: zhHans), "长桥证券")
        XCTAssertEqual(app.activeBrokerAccountLabel(locale: zhHans), "长桥证券 真实账户 ••0001")
        XCTAssertEqual(app.activeAccountContext?.brokerProvider, .longbridge)

        app.presentOAuthReconnectSheet(provider: .longbridge, targetEnvironment: .live)
        let prompt = try XCTUnwrap(app.oauthReconnectPrompt)
        XCTAssertEqual(prompt.provider, .longbridge)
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

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getQuotes,
            statusCode: 400,
            json: #"{"code":"failed_precondition","message":"market data is not configured"}"#
        )
        do {
            _ = try await marketClient.fetchMarketOverviewData()
            XCTFail("Expected fetchMarketOverviewData to throw when GetQuotes fails")
        } catch let error as VicuServerError {
            XCTAssertEqual(error.statusCode, 400)
        }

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

        let partial = try await marketClient.fetchAssetMarketData(symbol: "SPY", range: .oneDay)
        XCTAssertEqual(partial.stockSnapshot?.latestTrade?.price, 602.5)
        XCTAssertTrue(partial.bars.isEmpty)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getQuotes,
            statusCode: 503,
            json: #"{"code":"unavailable","message":"quotes unavailable"}"#
        )
        do {
            _ = try await marketClient.fetchAssetMarketData(symbol: "SPY", range: .oneDay)
            XCTFail("Expected fetchAssetMarketData to throw when both quotes and candlesticks fail")
        } catch let error as VicuServerError {
            XCTAssertEqual(error.statusCode, 503)
        }

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getCandlesticks,
            statusCode: 200,
            json: #"{"candlesticks":[]}"#
        )
        let emptyBars = try await marketClient.fetchAssetMarketData(symbol: "SPY", range: .oneDay)
        XCTAssertNil(emptyBars.stockSnapshot)
        XCTAssertTrue(emptyBars.bars.isEmpty)

        let mostActive = try await marketClient.fetchMostActiveMarketSymbols(top: 5, sort: .volume)
        XCTAssertEqual(mostActive.count, 5)
        XCTAssertTrue(mostActive.allSatisfy { $0.price == nil })
    }

    func testVicuMarketClientFetchesDepthForDetailAndSnapshotButNotLatestBar() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let (marketClient, transport) = try makeVicuMarketTestClient(now: now)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getQuotes,
            statusCode: 200,
            json: #"{"quotes":[{"symbol":"SOXL","lastDone":47.70,"prevClose":42.09,"timestamp":"2026-12-03T16:22:00Z"}]}"#
        )
        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getCandlesticks,
            statusCode: 200,
            json: #"{"candlesticks":[{"open":45.0,"high":48.0,"low":44.5,"close":47.70,"volume":1000,"timestamp":"2026-12-03T16:20:00Z"}]}"#
        )
        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getDepth,
            statusCode: 200,
            json: """
            {
              "asks": [
                {"position": 2, "price": 47.75, "volume": 300},
                {"position": 1, "price": 47.71, "volume": 120},
                {"position": 3, "price": 0, "volume": 50}
              ],
              "bids": [
                {"position": 2, "price": 47.65, "volume": 400},
                {"position": 1, "price": 47.69, "volume": 0}
              ]
            }
            """
        )

        let marketData = try await marketClient.fetchAssetMarketData(symbol: "SOXL", range: .oneDay)
        XCTAssertEqual(marketData.stockSnapshot?.latestTrade?.price, 47.70)
        XCTAssertEqual(marketData.stockSnapshot?.latestQuote?.askPrice, 47.71)
        XCTAssertEqual(marketData.stockSnapshot?.latestQuote?.askSize, 120)
        XCTAssertEqual(marketData.stockSnapshot?.latestQuote?.bidPrice, 47.69)
        XCTAssertNil(marketData.stockSnapshot?.latestQuote?.bidSize)
        XCTAssertEqual(marketData.stockSnapshot?.latestQuote?.spread ?? -1, 0.02, accuracy: 0.0001)

        let snapshot = try await marketClient.fetchStockSnapshot(symbol: "SOXL")
        XCTAssertEqual(snapshot?.latestQuote?.askPrice, 47.71)
        XCTAssertEqual(snapshot?.latestQuote?.bidPrice, 47.69)

        let depthCountBeforeLatestBar = await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Market.getDepth)
        XCTAssertEqual(depthCountBeforeLatestBar, 2)

        let latestBar = try await marketClient.fetchLatestStockBar(symbol: "SOXL")
        XCTAssertEqual(latestBar?.close, 47.70)
        let depthCountAfterLatestBar = await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Market.getDepth)
        XCTAssertEqual(depthCountAfterLatestBar, 2)
    }

    func testVicuMarketClientDegradesGracefullyWhenDepthFails() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let (marketClient, transport) = try makeVicuMarketTestClient(now: now)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getQuotes,
            statusCode: 200,
            json: #"{"quotes":[{"symbol":"SOXL","lastDone":47.70,"prevClose":42.09}]}"#
        )
        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getCandlesticks,
            statusCode: 200,
            json: #"{"candlesticks":[{"open":45.0,"high":48.0,"low":44.5,"close":47.70,"volume":1000,"timestamp":"2026-12-03T16:20:00Z"}]}"#
        )
        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getDepth,
            statusCode: 503,
            json: #"{"code":"unavailable","message":"depth unavailable"}"#
        )

        let marketData = try await marketClient.fetchAssetMarketData(symbol: "SOXL", range: .oneDay)
        XCTAssertEqual(marketData.stockSnapshot?.latestTrade?.price, 47.70)
        XCTAssertNil(marketData.stockSnapshot?.latestQuote)
        XCTAssertEqual(marketData.bars.count, 1)
    }

    func testVicuMarketStreamClientDepthPollingEmitsDeduplicatesAndRespectsIncludeDepth() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let (_, transport, connect) = try makeVicuMarketTestTransportAndClient(now: now)
        let streamClient = VicuMarketStreamClient(
            connect: connect,
            depthPollIntervalNanoseconds: 30_000_000
        )

        let noDepthBag = DisposeBag()
        let noDepthSub = streamClient.stream(symbol: "SOXL", includeDepth: false)
            .subscribe(onNext: { _ in })
        noDepthSub.disposed(by: noDepthBag)
        try await Task.sleep(nanoseconds: 80_000_000)
        let noDepthCount = await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Market.getDepth)
        XCTAssertEqual(noDepthCount, 0)
        streamClient.reset()

        await transport.setResponseSequence(
            forPathSuffix: APIPaths.VicuServer.Market.getDepth,
            responses: [
                .init(statusCode: 200, data: Data(#"{"asks":[{"position":1,"price":47.72,"volume":100}],"bids":[{"position":1,"price":47.70,"volume":200}]}"#.utf8)),
                .init(statusCode: 200, data: Data(#"{"asks":[{"position":1,"price":47.72,"volume":100}],"bids":[{"position":1,"price":47.70,"volume":200}]}"#.utf8)),
                .init(statusCode: 200, data: Data(#"{"asks":[{"position":1,"price":47.75,"volume":150}],"bids":[{"position":1,"price":47.71,"volume":250}]}"#.utf8))
            ]
        )

        var receivedQuotes: [AlpacaRealtimeQuote] = []
        let expectation = expectation(description: "Receives two distinct depth quotes")
        expectation.expectedFulfillmentCount = 1
        let depthBag = DisposeBag()
        streamClient.stream(symbol: "SOXL", includeDepth: true)
            .subscribe(onNext: { event in
                if case .quote(let quote) = event {
                    receivedQuotes.append(quote)
                    if receivedQuotes.count == 2 {
                        expectation.fulfill()
                    }
                }
            })
            .disposed(by: depthBag)

        await fulfillment(of: [expectation], timeout: 2.0)
        streamClient.reset()

        XCTAssertEqual(receivedQuotes.count, 2)
        XCTAssertEqual(receivedQuotes[0].bidPrice, 47.70)
        XCTAssertEqual(receivedQuotes[0].askPrice, 47.72)
        XCTAssertEqual(receivedQuotes[1].bidPrice, 47.71)
        XCTAssertEqual(receivedQuotes[1].askPrice, 47.75)
        let totalPolls = await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Market.getDepth)
        XCTAssertGreaterThanOrEqual(totalPolls, 3)
    }

    func testTransientSigningKeyErrorPreservesSessionWhileInvalidStoredKeyClearsIt() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let session = VicuSession(
            accessToken: "valid-token",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "valid-refresh",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "u-1",
            displayName: "User",
            identities: []
        )
        let sessionStore = InMemoryVicuSessionStore(initialSession: session)
        let keyStore = FailingDeviceKeyStore(errorToThrow: DeviceKeyError.keychainFailure(errSecInteractionNotAllowed))
        let clock = VicuSigningClock(nowProvider: { now })
        let signer = VicuRequestSigner(keyStore: keyStore, clock: clock)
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

        do {
            let _: EmptyAPIResponse = try await connect.post(
                path: APIPaths.VicuServer.Auth.getMe,
                body: [String: String](),
                auth: .requiredAppSession
            )
            XCTFail("Expected transient DeviceKeyError to be thrown")
        } catch let error as DeviceKeyError {
            XCTAssertEqual(error, .keychainFailure(errSecInteractionNotAllowed))
        }
        let persistedAfterPost = try sessionStore.load()
        XCTAssertEqual(persistedAfterPost, session)
        let clearCount1 = keyStore.clearCallCount
        XCTAssertEqual(clearCount1, 0)

        do {
            _ = try await coordinator.refreshSessionSingleFlight()
            XCTFail("Expected transient DeviceKeyError during refresh")
        } catch let error as DeviceKeyError {
            XCTAssertEqual(error, .keychainFailure(errSecInteractionNotAllowed))
        }
        let persistedAfterRefresh = try sessionStore.load()
        XCTAssertEqual(persistedAfterRefresh, session)
        let clearCount2 = keyStore.clearCallCount
        XCTAssertEqual(clearCount2, 0)

        keyStore.setError(DeviceKeyError.invalidStoredKey)
        do {
            let _: EmptyAPIResponse = try await connect.post(
                path: APIPaths.VicuServer.Auth.getMe,
                body: [String: String](),
                auth: .requiredAppSession
            )
            XCTFail("Expected VicuServerError.unauthenticatedSession")
        } catch let error as VicuServerError {
            XCTAssertEqual(error, .unauthenticatedSession)
        }
        let persistedAfterPermanent = try sessionStore.load()
        XCTAssertNil(persistedAfterPermanent)
        XCTAssertEqual(keyStore.clearCallCount, 1)
    }

    func testVicuOrderAssetAndScheduleDTOsAndRPCs() async throws {
        let bracketOrderJSON = Data("""
        {
          "id": "ord-parent",
          "symbol": "AAPL",
          "side": "ORDER_SIDE_BUY",
          "orderType": "ORDER_TYPE_TRAILING_STOP",
          "timeInForce": "TIME_IN_FORCE_DAY",
          "status": "new",
          "orderClass": "bracket",
          "failedAt": "2026-12-07T15:00:00Z",
          "replacedAt": "2026-12-07T15:01:00Z",
          "highWaterMark": "245.50",
          "legs": [
            {
              "id": "ord-tp",
              "symbol": "AAPL",
              "side": "ORDER_SIDE_SELL",
              "orderType": "ORDER_TYPE_LIMIT",
              "timeInForce": "TIME_IN_FORCE_GTC",
              "status": "held",
              "limitPrice": "260.00"
            }
          ]
        }
        """.utf8)
        let bracketOrder = try JSONDecoder().decode(VicuOrderDTO.self, from: bracketOrderJSON).toAlpacaOrder()
        XCTAssertEqual(bracketOrder.orderClass, "bracket")
        XCTAssertEqual(bracketOrder.failedAt, "2026-12-07T15:00:00Z")
        XCTAssertEqual(bracketOrder.replacedAt, "2026-12-07T15:01:00Z")
        XCTAssertEqual(bracketOrder.highWaterMark, "245.50")
        XCTAssertEqual(bracketOrder.legs?.count, 1)
        XCTAssertEqual(bracketOrder.legs?.first?.id, "ord-tp")
        XCTAssertEqual(bracketOrder.legs?.first?.limitPrice, "260.00")

        let simpleOrder = try JSONDecoder().decode(VicuOrderDTO.self, from: Data(#"{"id":"ord-simple","symbol":"SPY"}"#.utf8)).toAlpacaOrder()
        XCTAssertNil(simpleOrder.orderClass)
        XCTAssertNil(simpleOrder.legs)

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let (_, transport, connect) = try makeVicuMarketTestTransportAndClient(now: now)
        let sessionStore = InMemoryVicuSessionStore()
        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: VicuRequestSigner(keyStore: keyStore, clock: VicuSigningClock(nowProvider: { now })),
            transport: transport,
            baseURL: URL(string: "https://api.vicu.trading")!
        )
        let tradingClient = VicuTradingClient(connect: connect, sessionCoordinator: coordinator)
        let target = VicuAccountTargetDTO(provider: .alpaca, environment: .paper, identityID: "id-paper-1")

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Trading.getAsset,
            statusCode: 200,
            json: """
            {
              "asset": {
                "id": "asset-pltr",
                "assetClass": "us_equity",
                "exchange": "NASDAQ",
                "symbol": "PLTR",
                "name": "Palantir Technologies Inc.",
                "status": "active",
                "tradable": true,
                "maintenanceMarginRequirement": 100,
                "marginRequirementLong": "100",
                "marginRequirementShort": "100",
                "borrowStatus": "hard_to_borrow",
                "fractionable": true,
                "attributes": ["has_options"]
              }
            }
            """
        )
        let asset = try await tradingClient.getAsset(target: target, symbolOrAssetID: "PLTR")
        XCTAssertEqual(asset.symbol, "PLTR")
        XCTAssertEqual(asset.tradable, true)
        XCTAssertEqual(asset.marginable, false)
        XCTAssertEqual(asset.shortable, false)
        XCTAssertEqual(asset.easyToBorrow, false)
        XCTAssertEqual(asset.borrowStatus, "hard_to_borrow")
        XCTAssertEqual(asset.fractionable, true)
        XCTAssertEqual(asset.maintenanceMarginRequirement, 100)
        XCTAssertEqual(asset.attributes, ["has_options"])

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Trading.getMarketSchedule,
            statusCode: 200,
            json: """
            {
              "clock": {
                "timestamp": "2026-12-25T15:00:00Z",
                "isMarketDay": false,
                "isOpen": false,
                "nextOpen": "2026-12-28T14:30:00Z",
                "nextClose": "2026-12-28T21:00:00Z",
                "phase": "closed"
              },
              "calendar": [
                {
                  "date": "2026-12-24",
                  "coreStart": "2026-12-24T14:30:00Z",
                  "coreEnd": "2026-12-24T18:00:00Z",
                  "preStart": "2026-12-24T09:00:00Z",
                  "preEnd": "2026-12-24T14:30:00Z",
                  "postStart": "2026-12-24T18:00:00Z",
                  "postEnd": "2026-12-24T22:00:00Z",
                  "settlementDate": "2026-12-28"
                }
              ],
              "overnightCalendar": [
                {
                  "date": "2026-12-24",
                  "coreStart": "2026-12-24T01:00:00Z",
                  "coreEnd": "2026-12-24T09:00:00Z"
                }
              ]
            }
            """
        )
        let schedule = try await tradingClient.getMarketSchedule(target: target, startDate: "2026-12-24", endDate: "2026-12-28")
        XCTAssertFalse(schedule.clock.isMarketDay)
        XCTAssertFalse(schedule.clock.isOpen)
        XCTAssertEqual(schedule.clock.phase, "closed")
        XCTAssertEqual(schedule.calendar.count, 1)
        XCTAssertEqual(schedule.calendar.first?.coreEnd, "2026-12-24T18:00:00Z")
        XCTAssertEqual(schedule.overnightCalendar.count, 1)
    }

    @MainActor
    func testVicuMarketClientDoesNotFabricatePermissionsAndMarketsServiceUsesAuthoritativeAssetAndSchedule() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let (marketClient, transport, connect) = try makeVicuMarketTestTransportAndClient(now: now)

        let curatedAssets = try await marketClient.fetchAssets(assetClass: "us_equity")
        XCTAssertFalse(curatedAssets.isEmpty)
        XCTAssertTrue(curatedAssets.allSatisfy {
            $0.tradable == nil && $0.marginable == nil && $0.shortable == nil && $0.fractionable == nil && $0.attributes == nil
        })

        let sessionStore = InMemoryVicuSessionStore()
        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: VicuRequestSigner(keyStore: keyStore, clock: VicuSigningClock(nowProvider: { now })),
            transport: transport,
            baseURL: URL(string: "https://api.vicu.trading")!
        )
        let tradingClient = VicuTradingClient(connect: connect, sessionCoordinator: coordinator)
        let managedGateway = VicuTradingBrokerAdapter(trading: tradingClient, brokerage: FixedBrokerageService())

        let vicuMarketStub = ConfigurableVicuMarketService(
            assetMarketData: VicuAssetMarketData(
                stockSnapshot: nil,
                bars: [],
                chartBaseline: nil,
                latestBar: nil
            ),
            stockSnapshot: nil
        )
        let managedMarkets = MarketsService(
            vicuMarket: vicuMarketStub,
            broker: managedGateway
        )
        let managedContext = ActiveAccountContext(
            environment: .paper,
            brokerProvider: .alpaca,
            identityID: "id-paper-1",
            brokerAccountID: "acct-1",
            displayLabel: "••0001"
        )

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Trading.getAsset,
            statusCode: 200,
            json: """
            {
              "asset": {
                "id": "gme-uuid",
                "assetClass": "us_equity",
                "exchange": "NYSE",
                "symbol": "GME",
                "name": "GameStop Corp.",
                "status": "active",
                "tradable": true,
                "marginable": false,
                "shortable": false,
                "easyToBorrow": false,
                "fractionable": true,
                "attributes": ["has_options"]
              }
            }
            """
        )
        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Trading.getMarketSchedule,
            statusCode: 200,
            json: """
            {
              "clock": {
                "timestamp": "2026-12-25T15:00:00Z",
                "isMarketDay": false,
                "isOpen": false,
                "phase": "closed"
              },
              "calendar": [
                {
                  "date": "2026-12-24",
                  "coreStart": "2026-12-24T14:30:00Z",
                  "coreEnd": "2026-12-24T18:00:00Z"
                }
              ],
              "overnightCalendar": []
            }
            """
        )

        let managedDetail = try await managedMarkets.fetchAssetDetail(
            symbol: "GME",
            range: .oneDay,
            feed: .vicuServer,
            context: managedContext
        )
        XCTAssertEqual(managedDetail.asset.id, "gme-uuid")
        XCTAssertEqual(managedDetail.asset.name, "GameStop Corp.")
        XCTAssertEqual(managedDetail.asset.marginable, false)
        XCTAssertEqual(managedDetail.asset.shortable, false)
        XCTAssertEqual(managedDetail.asset.fractionable, true)
        XCTAssertEqual(managedDetail.asset.attributes, ["has_options"])
        XCTAssertNil(managedDetail.sessionProgress)

        let managedOverview = try await managedMarkets.fetchMarketOverview(context: managedContext)
        XCTAssertFalse(managedOverview.clock.isMarketDay)
        XCTAssertEqual(managedOverview.clock.phase, "closed")
        XCTAssertEqual(managedOverview.calendar.first?.coreEnd, "2026-12-24T18:00:00Z")

        let managedCurrentSnapshot = try await managedMarkets.fetchCurrentStockSnapshot(
            symbol: "GME",
            feed: .vicuServer,
            context: managedContext
        )
        XCTAssertNil(managedCurrentSnapshot.activeSession)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Trading.getMarketSchedule,
            statusCode: 501,
            json: #"{"code":"unimplemented","message":"not implemented"}"#
        )
        do {
            _ = try await managedMarkets.fetchMarketOverview(context: managedContext)
            XCTFail("Expected fetchMarketOverview to throw when GetMarketSchedule fails")
        } catch let error as VicuServerError {
            XCTAssertEqual(error.statusCode, 501)
        }
        do {
            _ = try await managedMarkets.fetchAssetDetail(
                symbol: "GME",
                range: .oneDay,
                feed: .vicuServer,
                context: managedContext
            )
            XCTFail("Expected fetchAssetDetail to throw when GetMarketSchedule fails")
        } catch let error as VicuServerError {
            XCTAssertEqual(error.statusCode, 501)
        }

        func makeOptionAccount(level: Int?) -> AlpacaAccount {
            AlpacaAccount(
                id: "acct-opt",
                accountNumber: "PA1",
                createdAt: nil,
                status: "ACTIVE",
                currency: "USD",
                buyingPower: "10000.00",
                regtBuyingPower: nil,
                daytradingBuyingPower: nil,
                effectiveBuyingPower: "10000.00",
                nonMarginableBuyingPower: "10000.00",
                optionsBuyingPower: "10000.00",
                bodDtbp: nil,
                cash: "10000.00",
                accruedFees: nil,
                portfolioValue: "10000.00",
                patternDayTrader: false,
                tradingBlocked: false,
                transfersBlocked: false,
                accountBlocked: false,
                tradeSuspendedByUser: false,
                multiplier: "2",
                shortingEnabled: true,
                equity: "10000.00",
                lastEquity: "10000.00",
                longMarketValue: nil,
                shortMarketValue: nil,
                positionMarketValue: nil,
                initialMargin: nil,
                maintenanceMargin: nil,
                lastMaintenanceMargin: nil,
                sma: nil,
                daytradeCount: 0,
                balanceAsOf: nil,
                cryptoStatus: nil,
                optionsApprovedLevel: level,
                optionsTradingLevel: level,
                cryptoTier: nil,
                intradayAdjustments: nil,
                pendingRegTAFFees: nil
            )
        }

        let optionStore = OptionTradeStore(
            contractSymbol: "NVDA261218C00140000",
            initialIntent: .buyToOpen,
            initialSnapshotModel: nil
        )
        optionStore.draft.quantityText = "1"
        optionStore.draft.limitPriceText = "2.50"

        optionStore.configureForTesting(account: makeOptionAccount(level: nil))
        XCTAssertFalse(optionStore.validation.issues.isEmpty, "Nil optionsTradingLevel must be blocked")

        optionStore.configureForTesting(account: makeOptionAccount(level: 0))
        XCTAssertFalse(optionStore.validation.issues.isEmpty, "optionsTradingLevel == 0 must be blocked")

        optionStore.configureForTesting(account: makeOptionAccount(level: 2))
        XCTAssertTrue(optionStore.validation.issues.isEmpty, "optionsTradingLevel == 2 must allow buyToOpen")
    }

    func testVicuAuthClientGenericBrokerOAuthMethodsAndLongbridgeSession() async throws {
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
                userID: "u-lb",
                displayName: "LB User",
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
        let client = VicuAuthClient(connect: connect, keyStore: keyStore, sessionCoordinator: coordinator)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.startBrokerOAuth,
            statusCode: 200,
            json: #"{"authorizeUrl":"https://openapi.longbridge.com/oauth2/authorize?state=lb-s1","state":"lb-s1"}"#
        )
        let start = try await client.startBrokerOAuth(provider: .longbridge, theme: .dark)
        XCTAssertEqual(start.state, "lb-s1")
        _ = try await client.startBrokerOAuth(provider: .longbridge, theme: .light)
        _ = try await client.startBrokerOAuth(provider: .longbridge, theme: nil)

        let startRequests = await transport.requests(forPathSuffix: APIPaths.VicuServer.Auth.startBrokerOAuth)
        XCTAssertEqual(startRequests.count, 3)
        let startBodies = try startRequests.map { request -> [String: Any] in
            let body = try XCTUnwrap(request.httpBody)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        }
        XCTAssertEqual(startBodies[0]["broker"] as? String, "BROKER_KIND_LONGBRIDGE")
        XCTAssertEqual(startBodies[0]["theme"] as? String, "CONSENT_THEME_DARK")
        XCTAssertEqual(startBodies[1]["broker"] as? String, "BROKER_KIND_LONGBRIDGE")
        XCTAssertEqual(startBodies[1]["theme"] as? String, "CONSENT_THEME_LIGHT")
        XCTAssertEqual(startBodies[2]["broker"] as? String, "BROKER_KIND_LONGBRIDGE")
        XCTAssertNil(startBodies[2]["theme"])

        let userJSON = """
        {"id":"u-lb","displayName":"LB User","identities":[{"id":"id-lb-1","provider":"longbridge","subject":"H10000001","env":"live","label":"Longbridge ••0001","oauthConnected":true}]}
        """
        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.loginWithBrokerOAuth,
            statusCode: 200,
            json: #"{"tokens":{"accessToken":"at-2","refreshToken":"rt-2"},"user":\#(userJSON),"created":true}"#
        )
        let loggedIn = try await client.loginWithBrokerOAuth(provider: .longbridge, code: "code-1", state: "lb-s1", deviceName: "iPhone")
        XCTAssertEqual(loggedIn.identities.first?.brokerProvider, .longbridge)
        XCTAssertEqual(loggedIn.identities.first?.tradeEnvironment, .live)

        let loginCount = await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Auth.loginWithBrokerOAuth)
        XCTAssertEqual(loginCount, 1)
    }

    func testGuestSessionBrowsesMarketsWithoutABrokerAccount() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let guest = VicuLinkedIdentity(
            id: "id-guest", provider: "guest", subject: "abc123", env: "", label: "",
            createdAt: now, lastLoginAt: now, oauthConnected: false
        )
        let alpaca = VicuLinkedIdentity(
            id: "id-alp", provider: "alpaca", subject: "acct-1", env: "live", label: "",
            createdAt: now, lastLoginAt: now, oauthConnected: true
        )
        var session = VicuSession(
            accessToken: "at", accessExpiresAt: now.addingTimeInterval(600), refreshToken: "rt",
            refreshExpiresAt: now.addingTimeInterval(86_400), userID: "user-guest", displayName: "Guest",
            identities: [guest]
        )

        XCTAssertTrue(guest.isGuest)
        XCTAssertNil(guest.brokerProvider)
        XCTAssertTrue(session.isGuest)
        XCTAssertNil(AccountContextResolver.resolve(environment: .live, session: session).context)

        let market = ActiveAccountContext.guestMarket(userID: session.userID)
        XCTAssertTrue(market.isGuest)
        XCTAssertEqual(market, ActiveAccountContext.guestMarket(userID: "user-guest"))
        XCTAssertNotEqual(market.cacheScopeID, ActiveAccountContext.guestMarket(userID: "other").cacheScopeID)
        let broker = ActiveAccountContext(
            environment: .live, brokerProvider: .alpaca, identityID: market.identityID,
            brokerAccountID: "", displayLabel: ""
        )
        XCTAssertFalse(broker.isGuest)
        XCTAssertNotEqual(market.cacheScopeID, broker.cacheScopeID)

        session.identities.append(alpaca)
        XCTAssertFalse(session.isGuest)
    }

    func testVicuAuthClientStartsAGuestSessionWithAFreshDeviceKey() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let keyStore = InMemoryDeviceKeyStore()
        let clock = VicuSigningClock(nowProvider: { now })
        let signer = VicuRequestSigner(keyStore: keyStore, clock: clock)
        let sessionStore = InMemoryVicuSessionStore()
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
        let client = VicuAuthClient(connect: connect, keyStore: keyStore, sessionCoordinator: coordinator)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.startGuestSession,
            statusCode: 200,
            json: #"{"tokens":{"accessToken":"at-g","refreshToken":"rt-g"},"user":{"id":"u-g","displayName":"Guest","identities":[{"id":"id-g","provider":"guest","subject":"abc","oauthConnected":false}]},"created":true}"#
        )

        let session = try await client.startGuestSession(deviceName: "iPhone")
        XCTAssertTrue(session.isGuest)
        XCTAssertEqual(session.userID, "u-g")
        XCTAssertEqual(session.accessToken, "at-g")
        XCTAssertEqual(try sessionStore.load()?.refreshToken, "rt-g")
        let requests = await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Auth.startGuestSession)
        XCTAssertEqual(requests, 1)
    }

    func testMarketsServiceServesGuestsFromBrokerFreeEndpoints() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let (_, transport, connect) = try makeVicuMarketTestTransportAndClient(now: now)
        let coordinator = connect.sessionCoordinator
        let markets = MarketsService(
            vicuMarket: ConfigurableVicuMarketService(
                assetMarketData: VicuAssetMarketData(stockSnapshot: nil, bars: [], chartBaseline: nil, latestBar: nil),
                stockSnapshot: nil
            ),
            broker: VicuTradingBrokerAdapter(
                trading: VicuTradingClient(connect: connect, sessionCoordinator: coordinator),
                brokerage: VicuBrokerageClient(connect: connect, sessionCoordinator: coordinator)
            )
        )

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Brokerage.getInstrument,
            statusCode: 200,
            json: #"{"instrument":{"symbol":"gme","name":"GameStop Corp.","exchange":"NYSE","assetClass":"ASSET_CLASS_EQUITY","active":true}}"#
        )
        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Brokerage.getTradingCalendar,
            statusCode: 200,
            json: #"{"clock":{"timestamp":"2026-12-25T15:00:00Z","isMarketDay":false,"isOpen":false,"phase":"closed"},"calendar":[{"date":"2026-12-24","coreStart":"2026-12-24T14:30:00Z","coreEnd":"2026-12-24T18:00:00Z"}],"overnightCalendar":[]}"#
        )

        let guest = ActiveAccountContext.guestMarket(userID: "u-g")
        let detail = try await markets.fetchAssetDetail(symbol: "GME", range: .oneDay, feed: .vicuServer, context: guest)
        XCTAssertEqual(detail.asset.symbol, "GME")
        XCTAssertEqual(detail.asset.name, "GameStop Corp.")

        let overview = try await markets.fetchMarketOverview(context: guest)
        XCTAssertEqual(overview.clock.phase, "closed")
        XCTAssertEqual(overview.calendar.first?.coreEnd, "2026-12-24T18:00:00Z")

        let asset = try await markets.fetchAsset(symbolOrAssetID: "GME", context: guest)
        XCTAssertEqual(asset.symbol, "GME")

        let tradingAssetCalls = await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Trading.getAsset)
        let tradingScheduleCalls = await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Trading.getMarketSchedule)
        XCTAssertEqual(tradingAssetCalls, 0)
        XCTAssertEqual(tradingScheduleCalls, 0)
        let calendarCalls = await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Brokerage.getTradingCalendar)
        XCTAssertEqual(calendarCalls, 2)
    }

    func testLongbridgeHistoryIsDailyOnly() {
        let brokers = BrokerCatalog.app
        XCTAssertTrue(brokers.isEnabled(.intradayPortfolioHistory, for: .alpaca))
        XCTAssertEqual(PortfolioHistoryRange.supported(intraday: true), PortfolioHistoryRange.allCases)
        XCTAssertEqual(PortfolioHistoryRange.oneDay.supported(intraday: true), .oneDay)

        XCTAssertFalse(brokers.isEnabled(.intradayPortfolioHistory, for: .longbridge))
        XCTAssertFalse(PortfolioHistoryRange.supported(intraday: false).contains(.oneDay))
        XCTAssertEqual(PortfolioHistoryRange.oneDay.supported(intraday: false), .oneWeek)
        XCTAssertEqual(PortfolioHistoryRange.threeMonths.supported(intraday: false), .threeMonths)
    }

    func testBrokerFeatureNeedsModuleSupportAndFlag() {
        let allOn = BrokerCatalog.app
        XCTAssertTrue(allOn.isEnabled(.remoteWatchlists, for: .alpaca))
        XCTAssertFalse(allOn.isEnabled(.remoteWatchlists, for: .longbridge))
        XCTAssertFalse(allOn.isEnabled(.bracketOrders, for: .alpaca))

        let flagged = BrokerCatalog(
            modules: [AlpacaModule(), LongbridgeModule()],
            flags: LocalFeatureFlags(off: [.remoteWatchlists])
        )
        XCTAssertFalse(flagged.isEnabled(.remoteWatchlists, for: .alpaca))
        XCTAssertTrue(flagged.isEnabled(.intradayPortfolioHistory, for: .alpaca))

        let alpacaOnly = BrokerCatalog(modules: [AlpacaModule()], flags: LocalFeatureFlags.allOn)
        XCTAssertFalse(alpacaOnly.isEnabled(.intradayPortfolioHistory, for: .longbridge))
    }

    @MainActor
    func testBrokerRuntimeRebuildsSessionPerAccount() {
        let runtime = BrokerRuntime(catalog: .app, core: .stub())
        XCTAssertNil(runtime.session)
        XCTAssertFalse(runtime.isEnabled(.intradayPortfolioHistory))

        let alpaca = ActiveAccountContext(
            environment: .paper,
            brokerProvider: .alpaca,
            identityID: "id-alpaca",
            brokerAccountID: "PA1",
            displayLabel: "••PA1"
        )
        runtime.activate(alpaca)
        XCTAssertTrue(runtime.session is AlpacaBrokerSession)
        XCTAssertTrue(runtime.isEnabled(.intradayPortfolioHistory))

        let first = runtime.session
        runtime.activate(alpaca)
        XCTAssertTrue(runtime.session === first)

        let longbridge = ActiveAccountContext(
            environment: .live,
            brokerProvider: .longbridge,
            identityID: "id-longbridge",
            brokerAccountID: "LB1",
            displayLabel: "••LB1"
        )
        runtime.activate(longbridge)
        XCTAssertTrue(runtime.session is LongbridgeBrokerSession)
        XCTAssertFalse(runtime.isEnabled(.intradayPortfolioHistory))
        XCTAssertTrue(runtime.isEnabled(.extendedHoursTrading))

        let longbridgePaper = ActiveAccountContext(
            environment: .paper,
            brokerProvider: .longbridge,
            identityID: "id-longbridge-paper",
            brokerAccountID: "LBPT1",
            displayLabel: "••LBPT1"
        )
        runtime.activate(longbridgePaper)
        XCTAssertFalse(runtime.isEnabled(.extendedHoursTrading))
        XCTAssertTrue(BrokerCatalog.app.isEnabled(.extendedHoursTrading, for: .alpaca, environment: .live))
        XCTAssertTrue(BrokerCatalog.app.isEnabled(.extendedHoursTrading, for: .alpaca, environment: .paper))
        XCTAssertTrue(BrokerCatalog.app.isEnabled(.extendedHoursTrading, for: .longbridge, environment: .live))
        XCTAssertFalse(BrokerCatalog.app.isEnabled(.extendedHoursTrading, for: .longbridge, environment: .paper))

        runtime.activate(nil)
        XCTAssertNil(runtime.session)
        XCTAssertFalse(runtime.isEnabled(.remoteWatchlists))
        XCTAssertFalse(runtime.isEnabled(.extendedHoursTrading))
    }

    @MainActor
    func testAppModelAccountSwitchAndPortfolioHistoryRangeClamping() async throws {
        let now = Date()
        let alpacaLive = VicuLinkedIdentity(
            id: "id-alp-live",
            provider: "alpaca",
            subject: "alpaca-live-1",
            env: "live",
            label: "Alpaca ••9876",
            createdAt: now.addingTimeInterval(-3600),
            lastLoginAt: now,
            oauthConnected: true
        )
        let longbridgeLive = VicuLinkedIdentity(
            id: "id-lb-live",
            provider: "longbridge",
            subject: "H10000001",
            env: "live",
            label: "Longbridge ••0001",
            createdAt: now.addingTimeInterval(-1800),
            lastLoginAt: now.addingTimeInterval(-60),
            oauthConnected: true
        )
        let session = VicuSession(
            accessToken: "at",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "user-switch",
            displayName: "Switcher",
            identities: [alpacaLive, longbridgeLive]
        )

        let tradingSpy = PortfolioHistoryTradingSpy()
        let services = AppServices.testing(vicuTrading: tradingSpy)
        try services.vicuSessionStore.save(session)
        let app = AppModel(services: services)
        var alpacaOnly = session
        alpacaOnly.identities = [alpacaLive]
        var longbridgeOnly = session
        longbridgeOnly.identities = [longbridgeLive]

        app.environment = .live
        app.vicuSession = alpacaOnly
        app.recomputeActiveAccountContext()

        XCTAssertEqual(app.activeAccountContext?.brokerProvider, .alpaca)
        XCTAssertFalse(app.isDailyPortfolioHistory)
        XCTAssertEqual(app.portfolio.historyRange, .oneDay)

        await app.refresh()
        XCTAssertEqual(app.portfolio.history.count, 2)
        XCTAssertNotNil(app.portfolio.historyByRange[.oneDay])

        app.vicuSession = longbridgeOnly
        app.recomputeActiveAccountContext()
        await app.refresh()
        XCTAssertEqual(app.activeAccountContext?.brokerProvider, .longbridge)
        XCTAssertTrue(app.isDailyPortfolioHistory)
        XCTAssertEqual(app.portfolio.historyRange, .oneWeek)
        XCTAssertNil(app.portfolio.historyByRange[.oneDay], "switching accounts must clear previous account's cached 1D history")
        XCTAssertNotNil(app.portfolio.historyByRange[.oneWeek])

        app.vicuSession = alpacaOnly
        app.recomputeActiveAccountContext()
        XCTAssertEqual(app.activeAccountContext?.brokerProvider, .alpaca)
        XCTAssertTrue(app.portfolio.historyByRange.isEmpty)
        app.vicuSession = longbridgeOnly
        app.recomputeActiveAccountContext()
        XCTAssertEqual(app.activeAccountContext?.brokerProvider, .longbridge)
        XCTAssertEqual(app.portfolio.historyRange, .oneWeek)

        await app.selectPortfolioHistoryRange(.oneDay)
        XCTAssertEqual(app.portfolio.historyRange, .oneWeek)

        app.portfolio.applyHistory([], for: .oneWeek)
        await tradingSpy.resetRecordedRanges()
        await app.refreshPortfolioHistory(for: .oneDay, forceRefresh: true)
        XCTAssertEqual(app.portfolio.historyRange, .oneWeek)
        let recorded = await tradingSpy.recordedRanges
        XCTAssertEqual(recorded, [.oneWeek])
        XCTAssertEqual(app.portfolio.history.count, 2)

        await tradingSpy.setUnimplemented(true)
        let initialNoticeID = app.portfolio.historyServerErrorNoticeID
        await app.refreshPortfolioHistory(for: .oneMonth, forceRefresh: true, isUserInitiated: true)
        XCTAssertNil(app.portfolio.historyError(for: .oneMonth))
        XCTAssertEqual(app.portfolio.historyServerErrorNoticeID, initialNoticeID)
    }

    func testLongbridgeWatchlistsShortCircuitLocally() async throws {
        XCTAssertFalse(BrokerCatalog.app.isEnabled(.remoteWatchlists, for: .longbridge))

        let tradingSpy = RecordingWatchlistTradingSpy()
        let configStore = MemoryAppConfigurationStore()
        let service = WatchlistsService(
            markets: DummyWatchlistMarketsService(),
            vicuTrading: tradingSpy,
            configurationStore: configStore
        )
        let lbContext = ActiveAccountContext(
            environment: .live,
            brokerProvider: .longbridge,
            identityID: "id-lb-1",
            brokerAccountID: "H10000001",
            displayLabel: "Longbridge ••0001"
        )
        _ = try await service.createWatchlist(name: "Core", symbols: ["AAPL"], context: lbContext)
        let lists = try await service.fetchWatchlists(context: lbContext)
        XCTAssertEqual(lists.count, 1)
        XCTAssertEqual(lists.first?.name, "Core")
        let remoteCalls = await tradingSpy.callCount
        XCTAssertEqual(remoteCalls, 0, "Long Bridge watchlists must short-circuit locally without remote RPCs")
    }

    @MainActor
    func testLongbridgeReconnectAndFirstSignInGoThroughBrokerOAuth() async throws {
        let now = Date()
        let expiredLongbridge = VicuLinkedIdentity(
            id: "id-lb-1",
            provider: "longbridge",
            subject: "H10000001",
            env: "live",
            label: "Longbridge ••0001",
            createdAt: now,
            lastLoginAt: now,
            oauthConnected: false
        )
        let initialSession = VicuSession(
            accessToken: "at",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "user-lb",
            displayName: "LB User",
            identities: [expiredLongbridge]
        )
        let connectedLongbridge = VicuLinkedIdentity(
            id: "id-lb-1",
            provider: "longbridge",
            subject: "H10000001",
            env: "live",
            label: "Longbridge ••0001",
            createdAt: now,
            lastLoginAt: now,
            oauthConnected: true
        )
        let refreshedSession = VicuSession(
            accessToken: "at-fresh",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt-fresh",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "user-lb",
            displayName: "LB User",
            identities: [connectedLongbridge]
        )
        let authSpy = RecordingBrokerAuthSpy(returnedSession: refreshedSession)
        let services = AppServices.testing(
            vicuAuth: authSpy,
            oauthCoordinator: StubOAuthCoordinator(result: .authorized(code: "lb-code", state: "state-1"))
        )
        let app = AppModel(services: services)
        app.environment = .live
        try services.vicuSessionStore.save(initialSession)
        app.vicuSession = initialSession
        app.recomputeActiveAccountContext()

        app.handleServerOAuthReconnectRequired(environment: .live, identityID: "id-lb-1")
        XCTAssertEqual(app.oauthReconnectPrompt?.provider, .longbridge)

        guard let prompt = app.oauthReconnectPrompt else {
            return XCTFail("Expected OAuth reconnect prompt")
        }
        let reconnectResult = await app.reconnectOAuth(prompt)
        guard case .success(.live) = reconnectResult else {
            return XCTFail("Expected Longbridge reconnect success, got \(reconnectResult)")
        }
        XCTAssertEqual(app.activeAccountContext?.brokerProvider, .longbridge)
        XCTAssertNil(app.oauthReconnectPrompt)
        XCTAssertEqual(app.environment, .live)
        let startBrokers = await authSpy.startedBrokers
        XCTAssertEqual(startBrokers, [.longbridge])
        let alpacaLogins = await authSpy.alpacaLoginCalls
        XCTAssertEqual(alpacaLogins, 0, "Long Bridge reconnect must never call Alpaca OAuth")

        app.vicuSession = nil
        app.recomputeActiveAccountContext()
        let signInResult = await app.signInWithBrokerOAuth(.longbridge)
        guard case .success(.live) = signInResult else {
            return XCTFail("Expected a first Longbridge sign-in without a session to succeed, got \(signInResult)")
        }
        XCTAssertEqual(app.activeAccountContext?.brokerProvider, .longbridge)
        XCTAssertEqual(app.environment, .live)

        app.handleServerOAuthReconnectRequired(environment: .live, identityID: "foreign-id")
        XCTAssertNil(app.oauthReconnectPrompt)

        var expiredLB = connectedLongbridge
        expiredLB.oauthConnected = false
        let expiredSession = VicuSession(
            accessToken: "at-expired",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt-expired",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "user-lb",
            displayName: "LB User",
            identities: [expiredLB]
        )
        try services.vicuSessionStore.save(expiredSession)
        app.handleServerOAuthReconnectRequired(environment: .live, identityID: "id-lb-1")
        XCTAssertEqual(app.oauthReconnectPrompt?.provider, .longbridge)
        XCTAssertEqual(app.oauthReconnectPrompt?.currentAccountLabel, "••0001", "the sheet already names the broker")
        let startsAfterSignIn = await authSpy.startedBrokers
        XCTAssertEqual(startsAfterSignIn, [.longbridge, .longbridge])
    }

    private func makeVicuMarketTestClient(now: Date) throws -> (VicuMarketClient, PathRoutedConnectTransport) {
        let (client, transport, _) = try makeVicuMarketTestTransportAndClient(now: now)
        return (client, transport)
    }

    private func makeVicuMarketTestTransportAndClient(
        now: Date
    ) throws -> (VicuMarketClient, PathRoutedConnectTransport, VicuConnectTransport) {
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
        return (VicuMarketClient(connect: connect), transport, connect)
    }
}

private actor PathRoutedConnectTransport: APITransport {
    struct Response {
        let statusCode: Int
        let data: Data
        let headers: [String: String]

        init(statusCode: Int, data: Data, headers: [String: String] = [:]) {
            self.statusCode = statusCode
            self.data = data
            self.headers = headers
        }
    }

    private var routes: [String: Response] = [:]
    private var sequences: [String: [Response]] = [:]
    private var requestedURLs: [URL] = []
    private var recordedRequests: [URLRequest] = []

    func setResponse(forPathSuffix suffix: String, statusCode: Int, headers: [String: String] = [:], json: String) {
        routes[suffix] = Response(statusCode: statusCode, data: Data(json.utf8), headers: headers)
    }

    func setResponseSequence(forPathSuffix suffix: String, responses: [Response]) {
        sequences[suffix] = responses
    }

    func requestCount(forPathSuffix suffix: String) -> Int {
        requestedURLs.filter { $0.path.hasSuffix(suffix) }.count
    }

    func requests(forPathSuffix suffix: String) -> [URLRequest] {
        recordedRequests.filter { ($0.url?.path ?? "").hasSuffix(suffix) }
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let url = request.url ?? URL(string: "https://api.vicu.trading")!
        requestedURLs.append(url)
        recordedRequests.append(request)
        let matched: Response
        if let seqKey = sequences.keys.first(where: { url.path.hasSuffix($0) }),
           var queue = sequences[seqKey], !queue.isEmpty {
            matched = queue.count > 1 ? queue.removeFirst() : queue[0]
            sequences[seqKey] = queue
        } else {
            matched = routes.first { url.path.hasSuffix($0.key) }?.value
                ?? Response(statusCode: 200, data: Data("{}".utf8))
        }
        var headerFields = ["Content-Type": "application/json"]
        for (key, value) in matched.headers {
            headerFields[key] = value
        }
        let response = HTTPURLResponse(
            url: url,
            statusCode: matched.statusCode,
            httpVersion: nil,
            headerFields: headerFields
        )!
        return (matched.data, response)
    }
}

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
    func fetchMarketOverviewData() async throws -> VicuMarketOverviewData {
        VicuMarketOverviewData(indexQuotes: [], mostActive: [])
    }
    func fetchMarketIndexQuotes() async throws -> [MarketIndexQuote] { [] }
    func fetchAssets(assetClass: String?) async throws -> [AlpacaAsset] { [] }
    func fetchAssetMarketData(symbol: String, range: AssetChartRange) async throws -> VicuAssetMarketData {
        throw APIClientError.emptyResponse
    }
    func fetchStockSnapshot(symbol: String) async throws -> AlpacaStockSnapshot? { nil }
    func fetchLatestStockBar(symbol: String) async throws -> AlpacaMarketBar? { nil }
    func fetchOptionChain(symbol: String, type: AlpacaOptionContractType?, expirationDate: String?, limit: Int, pageToken: String?) async throws -> AlpacaOptionChainPage {
        AlpacaOptionChainPage(snapshots: [], nextPageToken: nil)
    }
    func fetchOptionSnapshots(symbols: [String], limit: Int) async throws -> AlpacaOptionSnapshotsPage {
        AlpacaOptionSnapshotsPage(snapshots: [], nextPageToken: nil)
    }
    func fetchLatestOptionTrades(symbols: [String]) async throws -> [String: AlpacaOptionTrade] { [:] }
    func fetchOptionExpirations(symbol: String) async throws -> [String] { [] }
    func fetchMarketSymbols(symbols: [String]) async throws -> [MarketActiveSymbol] { [] }
    func fetchMostActiveMarketSymbols(top: Int, sort: MarketMostActiveSort) async throws -> [MarketActiveSymbol] { [] }
}

private struct StubVicuAuthService: VicuAuthServicing {
    let returnedSession: VicuSession

    func startGuestSession(deviceName: String) async throws -> VicuSession {
        throw APIClientError.invalidResponse
    }

    func startAlpacaOAuth(environment: TradeEnvironment) async throws -> AlpacaOAuthStartChallenge {
        AlpacaOAuthStartChallenge(
            authorizeURL: URL(string: "https://app.alpaca.markets/oauth/authorize?state=state-1")!,
            state: "state-1"
        )
    }
    func loginWithAlpacaOAuth(code: String, state: String, deviceName: String) async throws -> VicuSession {
        returnedSession
    }
    func startBrokerOAuth(provider: BrokerProvider, theme: OAuthConsentTheme?) async throws -> AlpacaOAuthStartChallenge {
        AlpacaOAuthStartChallenge(
            authorizeURL: URL(string: "https://openapi.longbridge.com/oauth2/authorize?state=state-1")!,
            state: "state-1"
        )
    }
    func loginWithBrokerOAuth(provider: BrokerProvider, code: String, state: String, deviceName: String) async throws -> VicuSession {
        returnedSession
    }
    func fetchCurrentUser() async throws -> VicuSession { returnedSession }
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

private struct ConfigurableVicuMarketService: VicuMarketServicing {
    let assetMarketData: VicuAssetMarketData
    let stockSnapshot: AlpacaStockSnapshot?

    func fetchMarketOverviewData() async throws -> VicuMarketOverviewData {
        VicuMarketOverviewData(indexQuotes: [], mostActive: [])
    }
    func fetchMarketIndexQuotes() async throws -> [MarketIndexQuote] { [] }
    func fetchAssets(assetClass: String?) async throws -> [AlpacaAsset] { [] }
    func fetchAssetMarketData(symbol: String, range: AssetChartRange) async throws -> VicuAssetMarketData {
        assetMarketData
    }
    func fetchStockSnapshot(symbol: String) async throws -> AlpacaStockSnapshot? { stockSnapshot }
    func fetchLatestStockBar(symbol: String) async throws -> AlpacaMarketBar? { nil }
    func fetchOptionChain(symbol: String, type: AlpacaOptionContractType?, expirationDate: String?, limit: Int, pageToken: String?) async throws -> AlpacaOptionChainPage {
        AlpacaOptionChainPage(snapshots: [], nextPageToken: nil)
    }
    func fetchOptionSnapshots(symbols: [String], limit: Int) async throws -> AlpacaOptionSnapshotsPage {
        AlpacaOptionSnapshotsPage(snapshots: [], nextPageToken: nil)
    }
    func fetchLatestOptionTrades(symbols: [String]) async throws -> [String: AlpacaOptionTrade] { [:] }
    func fetchOptionExpirations(symbol: String) async throws -> [String] { [] }
    func fetchMarketSymbols(symbols: [String]) async throws -> [MarketActiveSymbol] { [] }
    func fetchMostActiveMarketSymbols(top: Int, sort: MarketMostActiveSort) async throws -> [MarketActiveSymbol] { [] }
}

private final class FailingDeviceKeyStore: DeviceKeyStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var errorToThrow: Error
    private(set) var clearCallCount = 0

    init(errorToThrow: Error) {
        self.errorToThrow = errorToThrow
    }

    func setError(_ error: Error) {
        lock.withLock { errorToThrow = error }
    }

    func generatePendingKey() throws -> PendingDeviceKey {
        let key = SoftwareDeviceSigningKey()
        return PendingDeviceKey(key: key) {}
    }

    func loadSigningKey() throws -> (any DeviceSigningKey)? {
        throw lock.withLock { errorToThrow }
    }

    func clear() throws {
        lock.withLock { clearCallCount += 1 }
    }
}

private actor PortfolioHistoryTradingSpy: VicuTradingServicing {
    private(set) var recordedRanges: [PortfolioHistoryRange] = []
    private var returnsUnimplemented = false

    func resetRecordedRanges() {
        recordedRanges = []
    }

    func setUnimplemented(_ value: Bool) {
        returnsUnimplemented = value
    }

    func getAccount(target: VicuAccountTargetDTO) async throws -> AlpacaAccount {
        AlpacaAccount(
            id: target.identityId ?? "acct",
            accountNumber: "ACCT-1",
            createdAt: nil,
            status: "ACTIVE",
            currency: "USD",
            buyingPower: "10000",
            regtBuyingPower: "10000",
            daytradingBuyingPower: "10000",
            effectiveBuyingPower: "10000",
            nonMarginableBuyingPower: "10000",
            optionsBuyingPower: "10000",
            bodDtbp: nil,
            cash: "10000",
            accruedFees: nil,
            portfolioValue: "10500",
            patternDayTrader: false,
            tradingBlocked: false,
            transfersBlocked: false,
            accountBlocked: false,
            tradeSuspendedByUser: false,
            multiplier: "1",
            shortingEnabled: false,
            equity: "10500",
            lastEquity: "10400",
            longMarketValue: "500",
            shortMarketValue: "0",
            positionMarketValue: "500",
            initialMargin: nil,
            maintenanceMargin: nil,
            lastMaintenanceMargin: nil,
            sma: nil,
            daytradeCount: 0,
            balanceAsOf: nil,
            cryptoStatus: nil,
            optionsApprovedLevel: nil,
            optionsTradingLevel: nil,
            cryptoTier: nil,
            intradayAdjustments: nil,
            pendingRegTAFFees: nil
        )
    }

    func getPortfolioHistory(target: VicuAccountTargetDTO, range: PortfolioHistoryRange, accountCreatedAt: String?) async throws -> [PortfolioHistoryPoint] {
        recordedRanges.append(range)
        if returnsUnimplemented {
            throw VicuServerError.connectError(statusCode: 501, code: "unimplemented", message: "unsupported", reason: nil, metadata: [:])
        }
        let now = Date()
        return [
            PortfolioHistoryPoint(date: now.addingTimeInterval(-86_400), equity: 10_000, profitLoss: 0, profitLossPercent: 0),
            PortfolioHistoryPoint(date: now, equity: 10_500, profitLoss: 500, profitLossPercent: 0.05)
        ]
    }
    func closePosition(target: VicuAccountTargetDTO, symbolOrAssetID: String) async throws -> AlpacaOrder { throw APIClientError.emptyResponse }
    func listOrders(target: VicuAccountTargetDTO, status: String, limit: Int, symbols: [String]?, after: Date?, nested: Bool) async throws -> [AlpacaOrder] { [] }
    func getOrder(target: VicuAccountTargetDTO, orderID: String, nested: Bool) async throws -> AlpacaOrder { throw APIClientError.emptyResponse }
    func placeOrder(target: VicuAccountTargetDTO, draft: OrderDraft, clientOrderID: String?) async throws -> AlpacaOrder { throw APIClientError.emptyResponse }
    func replaceOrder(target: VicuAccountTargetDTO, orderID: String, request: AlpacaReplaceOrderRequest) async throws -> AlpacaOrder { throw APIClientError.emptyResponse }
    func cancelOrder(target: VicuAccountTargetDTO, orderID: String) async throws {}
    func getAsset(target: VicuAccountTargetDTO, symbolOrAssetID: String) async throws -> AlpacaAsset { throw APIClientError.emptyResponse }
    func getMarketSchedule(target: VicuAccountTargetDTO, startDate: String?, endDate: String?) async throws -> BrokerMarketSchedule { throw APIClientError.emptyResponse }
    func listWatchlists(target: VicuAccountTargetDTO, includeAssets: Bool) async throws -> [AlpacaWatchlist] { [] }
    func getWatchlist(target: VicuAccountTargetDTO, watchlistID: String) async throws -> AlpacaWatchlist { throw APIClientError.emptyResponse }
    func createWatchlist(target: VicuAccountTargetDTO, name: String, symbols: [String]) async throws -> AlpacaWatchlist { throw APIClientError.emptyResponse }
    func updateWatchlist(target: VicuAccountTargetDTO, watchlistID: String, name: String, symbols: [String]) async throws -> AlpacaWatchlist { throw APIClientError.emptyResponse }
    func deleteWatchlist(target: VicuAccountTargetDTO, watchlistID: String) async throws {}
    func addWatchlistSymbol(target: VicuAccountTargetDTO, watchlistID: String, symbol: String) async throws -> AlpacaWatchlist { throw APIClientError.emptyResponse }
    func removeWatchlistSymbol(target: VicuAccountTargetDTO, watchlistID: String, symbol: String) async throws -> AlpacaWatchlist { throw APIClientError.emptyResponse }
}

private actor RecordingWatchlistTradingSpy: VicuTradingServicing {
    private(set) var callCount = 0

    func getAccount(target: VicuAccountTargetDTO) async throws -> AlpacaAccount { callCount += 1; throw APIClientError.emptyResponse }
    func getPortfolioHistory(target: VicuAccountTargetDTO, range: PortfolioHistoryRange, accountCreatedAt: String?) async throws -> [PortfolioHistoryPoint] { callCount += 1; return [] }
    func closePosition(target: VicuAccountTargetDTO, symbolOrAssetID: String) async throws -> AlpacaOrder { callCount += 1; throw APIClientError.emptyResponse }
    func listOrders(target: VicuAccountTargetDTO, status: String, limit: Int, symbols: [String]?, after: Date?, nested: Bool) async throws -> [AlpacaOrder] { callCount += 1; return [] }
    func getOrder(target: VicuAccountTargetDTO, orderID: String, nested: Bool) async throws -> AlpacaOrder { callCount += 1; throw APIClientError.emptyResponse }
    func placeOrder(target: VicuAccountTargetDTO, draft: OrderDraft, clientOrderID: String?) async throws -> AlpacaOrder { callCount += 1; throw APIClientError.emptyResponse }
    func replaceOrder(target: VicuAccountTargetDTO, orderID: String, request: AlpacaReplaceOrderRequest) async throws -> AlpacaOrder { callCount += 1; throw APIClientError.emptyResponse }
    func cancelOrder(target: VicuAccountTargetDTO, orderID: String) async throws { callCount += 1 }
    func getAsset(target: VicuAccountTargetDTO, symbolOrAssetID: String) async throws -> AlpacaAsset { callCount += 1; throw APIClientError.emptyResponse }
    func getMarketSchedule(target: VicuAccountTargetDTO, startDate: String?, endDate: String?) async throws -> BrokerMarketSchedule { callCount += 1; throw APIClientError.emptyResponse }
    func listWatchlists(target: VicuAccountTargetDTO, includeAssets: Bool) async throws -> [AlpacaWatchlist] { callCount += 1; return [] }
    func getWatchlist(target: VicuAccountTargetDTO, watchlistID: String) async throws -> AlpacaWatchlist { callCount += 1; throw APIClientError.emptyResponse }
    func createWatchlist(target: VicuAccountTargetDTO, name: String, symbols: [String]) async throws -> AlpacaWatchlist { callCount += 1; throw APIClientError.emptyResponse }
    func updateWatchlist(target: VicuAccountTargetDTO, watchlistID: String, name: String, symbols: [String]) async throws -> AlpacaWatchlist { callCount += 1; throw APIClientError.emptyResponse }
    func deleteWatchlist(target: VicuAccountTargetDTO, watchlistID: String) async throws { callCount += 1 }
    func addWatchlistSymbol(target: VicuAccountTargetDTO, watchlistID: String, symbol: String) async throws -> AlpacaWatchlist { callCount += 1; throw APIClientError.emptyResponse }
    func removeWatchlistSymbol(target: VicuAccountTargetDTO, watchlistID: String, symbol: String) async throws -> AlpacaWatchlist { callCount += 1; throw APIClientError.emptyResponse }
}

private actor DummyWatchlistMarketsService: MarketsServicing {
    func fetchMarketSymbols(symbols: [String], context: ActiveAccountContext) async throws -> [MarketActiveSymbol] { [] }
    func fetchMarketOverview(context: ActiveAccountContext) async throws -> MarketOverview { throw APIClientError.emptyResponse }
    func fetchMarketIndexQuotes(feed: AlpacaMarketDataFeed, context: ActiveAccountContext) async throws -> [MarketIndexQuote] { [] }
    func fetchAssets(assetClass: String?, context: ActiveAccountContext) async throws -> [AlpacaAsset] { [] }
    func fetchAsset(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaAsset { throw APIClientError.emptyResponse }
    func fetchAssetDetail(symbol: String, range: AssetChartRange, feed: AlpacaMarketDataFeed, context: ActiveAccountContext) async throws -> AssetDetailSnapshot { throw APIClientError.emptyResponse }
    func fetchStockSnapshot(symbol: String, feed: AlpacaMarketDataFeed, context: ActiveAccountContext) async throws -> AlpacaStockSnapshot? { nil }
    func fetchCurrentStockSnapshot(symbol: String, feed: AlpacaMarketDataFeed, context: ActiveAccountContext) async throws -> AlpacaResolvedStockSnapshot { throw APIClientError.emptyResponse }
    func fetchLatestStockBar(symbol: String, feed: AlpacaMarketDataFeed, context: ActiveAccountContext) async throws -> AlpacaMarketBar? { nil }
    func fetchOptionChain(symbol: String, feed: AlpacaOptionFeed, type: AlpacaOptionContractType?, expirationDate: String?, limit: Int, pageToken: String?, context: ActiveAccountContext) async throws -> AlpacaOptionChainPage { AlpacaOptionChainPage(snapshots: [], nextPageToken: nil) }
    func fetchOptionSnapshots(symbols: [String], feed: AlpacaOptionFeed, limit: Int, pageToken: String?, context: ActiveAccountContext) async throws -> AlpacaOptionSnapshotsPage { AlpacaOptionSnapshotsPage(snapshots: [], nextPageToken: nil) }
    func fetchOptionBars(symbol: String, range: AssetChartRange, feed: AlpacaOptionFeed, limit: Int, pageToken: String?, sort: AlpacaSortDirection, context: ActiveAccountContext) async throws -> AlpacaOptionBarsPage { AlpacaOptionBarsPage(bars: [], nextPageToken: nil) }
    func fetchOptionTrades(symbol: String, range: AssetChartRange, feed: AlpacaOptionFeed, limit: Int, pageToken: String?, sort: AlpacaSortDirection, context: ActiveAccountContext) async throws -> AlpacaOptionTradesPage { AlpacaOptionTradesPage(trades: [], nextPageToken: nil) }
    func fetchLatestOptionTrades(symbols: [String], feed: AlpacaOptionFeed, context: ActiveAccountContext) async throws -> [String: AlpacaOptionTrade] { [:] }
    func fetchOptionContracts(symbol: String, expirationDateGTE: String?, expirationDateLTE: String?, limit: Int, pageToken: String?, context: ActiveAccountContext) async throws -> AlpacaOptionContractsPage { AlpacaOptionContractsPage(contracts: [], nextPageToken: nil) }
    func fetchNews(symbols: [String], start: Date?, end: Date?, limit: Int, pageToken: String?, context: ActiveAccountContext) async throws -> AlpacaNewsPage { AlpacaNewsPage(articles: [], nextPageToken: nil) }
    func fetchMostActiveMarketSymbols(top: Int, sort: MarketMostActiveSort, context: ActiveAccountContext) async throws -> [MarketActiveSymbol] { [] }
}

private actor RecordingBrokerAuthSpy: VicuAuthServicing {
    let returnedSession: VicuSession
    private(set) var startedBrokers: [BrokerProvider] = []
    private(set) var alpacaLoginCalls = 0

    init(returnedSession: VicuSession) {
        self.returnedSession = returnedSession
    }

    private var challenge: AlpacaOAuthStartChallenge {
        AlpacaOAuthStartChallenge(
            authorizeURL: URL(string: "https://openapi.longbridge.com/oauth2/authorize?state=state-1")!,
            state: "state-1"
        )
    }

    func startGuestSession(deviceName: String) async throws -> VicuSession {
        throw APIClientError.invalidResponse
    }

    func startAlpacaOAuth(environment: TradeEnvironment) async throws -> AlpacaOAuthStartChallenge {
        alpacaLoginCalls += 1
        return challenge
    }

    func loginWithAlpacaOAuth(code: String, state: String, deviceName: String) async throws -> VicuSession {
        alpacaLoginCalls += 1
        return returnedSession
    }

    func startBrokerOAuth(provider: BrokerProvider, theme: OAuthConsentTheme?) async throws -> AlpacaOAuthStartChallenge {
        startedBrokers.append(provider)
        return challenge
    }

    func loginWithBrokerOAuth(provider: BrokerProvider, code: String, state: String, deviceName: String) async throws -> VicuSession {
        returnedSession
    }

    func fetchCurrentUser() async throws -> VicuSession { returnedSession }
    func deleteAccount() async throws {}
    func logout() async {}
}

extension AppModel {
    func activateTestAccount(environment: TradeEnvironment) {
        let now = Date()
        let session = VicuSession(
            accessToken: "at",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "test-user",
            displayName: "Test",
            identities: [
                VicuLinkedIdentity(
                    id: "test-identity",
                    provider: "alpaca",
                    subject: "test-account",
                    env: environment.rawValue,
                    label: "Alpaca \(environment.rawValue) ••0001",
                    createdAt: now,
                    lastLoginAt: now,
                    oauthConnected: true
                )
            ]
        )
        if (try? services.deviceKeyStore.loadSigningKey()) == nil {
            if let pending = try? services.deviceKeyStore.generatePendingKey() {
                try? pending.commit()
            }
        }
        try? services.vicuSessionStore.save(session)
        vicuSession = session
        self.environment = environment
        recomputeActiveAccountContext()
    }
}

private struct OfflineTestTransport: APITransport {
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        throw APIClientError.underlying("Offline test transport: \(request.url?.path ?? "")")
    }
}

private struct OfflineVicuAuthClient: VicuAuthServicing {
    func startGuestSession(deviceName: String) async throws -> VicuSession {
        throw APIClientError.invalidResponse
    }

    func startAlpacaOAuth(environment: TradeEnvironment) async throws -> AlpacaOAuthStartChallenge {
        throw APIClientError.underlying("Offline test auth")
    }
    func loginWithAlpacaOAuth(code: String, state: String, deviceName: String) async throws -> VicuSession {
        throw APIClientError.underlying("Offline test auth")
    }
    func startBrokerOAuth(provider: BrokerProvider, theme: OAuthConsentTheme?) async throws -> AlpacaOAuthStartChallenge {
        throw APIClientError.underlying("Offline test auth")
    }
    func loginWithBrokerOAuth(provider: BrokerProvider, code: String, state: String, deviceName: String) async throws -> VicuSession {
        throw APIClientError.underlying("Offline test auth")
    }
    func fetchCurrentUser() async throws -> VicuSession {
        throw APIClientError.underlying("Offline test auth")
    }
    func deleteAccount() async throws {
        throw APIClientError.underlying("Offline test auth")
    }
    func logout() async {}
}

private struct OfflineVicuCompanyClient: VicuCompanyServicing {
    func searchCompanies(
        query: String,
        scope: CompanySearchScope,
        symbols: [String],
        limit: Int,
        localeIdentifier: String
    ) async throws -> [CompanySearchHit] {
        []
    }
}

extension AppServices {
    static func testing(
        broker: (any BrokerGateway)? = nil,
        vicuAuth: (any VicuAuthServicing)? = nil,
        vicuTrading: (any VicuTradingServicing)? = nil,
        vicuMarket: (any VicuMarketServicing)? = nil,
        vicuTheme: (any VicuThemeServicing)? = nil,
        vicuCompany: (any VicuCompanyServicing)? = nil,
        vicuMarketIntelligence: (any VicuMarketIntelligenceServicing)? = nil,
        vicuAssistant: (any VicuAssistantServicing)? = nil,
        vicuMarketStream: any VicuMarketStreaming = NoopVicuMarketStreamClient(),
        vicuSessionStore: any VicuSessionStoring = InMemoryVicuSessionStore(),
        deviceKeyStore: any DeviceKeyStoring = InMemoryDeviceKeyStore(),
        signer: VicuRequestSigner? = nil,
        sessionCoordinator: VicuSessionCoordinator? = nil,
        oauthCoordinator: (any AlpacaOAuthCoordinating)? = nil,
        home: (any HomeServicing)? = nil,
        intelligence: (any PortfolioIntelligenceServicing)? = nil,
        marketIntelligence: (any MarketIntelligenceServicing)? = nil,
        portfolio: (any PortfolioServicing)? = nil,
        orders: (any OrdersServicing)? = nil,
        markets: (any MarketsServicing)? = nil,
        watchlists: (any WatchlistsServicing)? = nil,
        trade: (any TradeServicing)? = nil,
        appNotifier: any AppNotifying = NoopAppNotificationCenter(),
        configurationStore: (any AppConfigurationStoring)? = nil,
        pageCache: (any PageCacheStoring)? = nil,
        brokerage: (any BrokerageServicing)? = nil
    ) -> AppServices {
        let resolvedSigner = signer ?? sessionCoordinator?.signer ?? VicuRequestSigner(keyStore: deviceKeyStore)
        let resolvedCoordinator = sessionCoordinator ?? VicuSessionCoordinator(
            sessionStore: vicuSessionStore,
            signer: resolvedSigner,
            transport: OfflineTestTransport(),
            baseURL: APIPaths.VicuServer.defaultBaseURL
        )
        return AppServices(
            broker: broker,
            brokerage: brokerage ?? FixedBrokerageService(),
            vicuAuth: vicuAuth ?? OfflineVicuAuthClient(),
            vicuTrading: vicuTrading ?? RecordingWatchlistTradingSpy(),
            vicuMarket: vicuMarket ?? StubVicuMarketService(),
            vicuTheme: vicuTheme ?? NoopVicuThemeClient(),
            vicuCompany: vicuCompany ?? OfflineVicuCompanyClient(),
            vicuMarketIntelligence: vicuMarketIntelligence ?? NoopVicuMarketIntelligenceClient(),
            vicuAssistant: vicuAssistant ?? NoopVicuAssistantClient(),
            vicuMarketStream: vicuMarketStream,
            vicuSessionStore: vicuSessionStore,
            deviceKeyStore: deviceKeyStore,
            signer: resolvedSigner,
            sessionCoordinator: resolvedCoordinator,
            oauthCoordinator: oauthCoordinator,
            home: home,
            intelligence: intelligence,
            marketIntelligence: marketIntelligence,
            portfolio: portfolio,
            orders: orders,
            markets: markets,
            watchlists: watchlists,
            trade: trade,
            appNotifier: appNotifier,
            configurationStore: configurationStore ?? MemoryAppConfigurationStore(),
            pageCache: pageCache ?? MemoryPageCacheStore()
        )
    }
}

final class OAuthSessionRefactorTests: XCTestCase {
    private final class NSLockBox<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var value: T
        init(_ value: T) { self.value = value }
        func set(_ newValue: T) { lock.withLock { value = newValue } }
        func get() -> T { lock.withLock { value } }
    }
    private actor GatedRefreshTransport: APITransport {
        struct Response {
            let statusCode: Int
            let data: Data
        }

        private let refreshStatusCode: Int
        private let refreshJSON: String
        private var refreshStartedContinuation: CheckedContinuation<Void, Never>?
        private var refreshGateContinuation: CheckedContinuation<Void, Never>?
        private var refreshDidStart = false
        private(set) var paths: [String] = []
        private(set) var bodiesByPath: [String: [Data]] = [:]

        init(refreshStatusCode: Int, refreshJSON: String) {
            self.refreshStatusCode = refreshStatusCode
            self.refreshJSON = refreshJSON
        }

        func waitForRefreshStart() async {
            if refreshDidStart { return }
            await withCheckedContinuation { continuation in
                refreshStartedContinuation = continuation
            }
        }

        func resumeRefresh() {
            refreshGateContinuation?.resume()
            refreshGateContinuation = nil
        }

        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            let url = request.url ?? APIPaths.VicuServer.defaultBaseURL
            paths.append(url.path)
            if let body = request.httpBody {
                bodiesByPath[url.path, default: []].append(body)
            }
            if url.path.hasSuffix(APIPaths.VicuServer.Auth.refresh) {
                refreshDidStart = true
                refreshStartedContinuation?.resume()
                refreshStartedContinuation = nil
                await withCheckedContinuation { continuation in
                    refreshGateContinuation = continuation
                }
                let response = HTTPURLResponse(
                    url: url,
                    statusCode: refreshStatusCode,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!
                return (Data(refreshJSON.utf8), response)
            }
            let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            return (Data("{}".utf8), response)
        }
    }

    private final class CapturingOAuthCoordinator: AlpacaOAuthCoordinating {
        private var outcomes: [Result<AlpacaOAuthWebResult, Error>]
        private(set) var openedURLs: [URL] = []

        init(outcomes: [Result<AlpacaOAuthWebResult, Error>]) {
            self.outcomes = outcomes
        }

        func authenticate(authorizeURL: URL, expectedState: String) async throws -> AlpacaOAuthWebResult {
            openedURLs.append(authorizeURL)
            let next = outcomes.isEmpty ? .success(.cancelled) : outcomes.removeFirst()
            return try next.get()
        }
    }

    private actor SequentialAuthSpy: VicuAuthServicing {
        var nextSession: VicuSession
        var guestSession: VicuSession?
        var alpacaLoginError: Error?
        private(set) var alpacaStartEnvs: [TradeEnvironment] = []
        private(set) var brokerStartProviders: [BrokerProvider] = []
        private(set) var logoutCalls = 0
        private(set) var deleteAccountCalls = 0
        var shouldFailDeleteAccount = false

        init(nextSession: VicuSession, guestSession: VicuSession? = nil) {
            self.nextSession = nextSession
            self.guestSession = guestSession
        }

        func startGuestSession(deviceName: String) async throws -> VicuSession {
            if let guestSession {
                return guestSession
            }
            throw APIClientError.invalidResponse
        }

        func setNextSession(_ session: VicuSession) {
            nextSession = session
        }

        func startAlpacaOAuth(environment: TradeEnvironment) async throws -> AlpacaOAuthStartChallenge {
            alpacaStartEnvs.append(environment)
            return AlpacaOAuthStartChallenge(
                authorizeURL: URL(string: "https://app.alpaca.markets/oauth/authorize?state=alp-\(environment.rawValue)")!,
                state: "alp-\(environment.rawValue)"
            )
        }

        func loginWithAlpacaOAuth(code: String, state: String, deviceName: String) async throws -> VicuSession {
            if let alpacaLoginError { throw alpacaLoginError }
            return nextSession
        }

        func startBrokerOAuth(provider: BrokerProvider, theme: OAuthConsentTheme?) async throws -> AlpacaOAuthStartChallenge {
            brokerStartProviders.append(provider)
            return AlpacaOAuthStartChallenge(
                authorizeURL: URL(string: "https://openapi.longbridge.com/oauth2/authorize?state=lb-state")!,
                state: "lb-state"
            )
        }

        func loginWithBrokerOAuth(provider: BrokerProvider, code: String, state: String, deviceName: String) async throws -> VicuSession {
            nextSession
        }

        func fetchCurrentUser() async throws -> VicuSession { nextSession }

        func deleteAccount() async throws {
            deleteAccountCalls += 1
            if shouldFailDeleteAccount {
                throw APIClientError.underlying("Delete failed")
            }
        }

        func logout() async {
            logoutCalls += 1
        }
    }

    private func makeSession(
        userID: String,
        identityID: String,
        provider: BrokerProvider = .alpaca,
        environment: TradeEnvironment = .paper,
        oauthConnected: Bool = true
    ) -> VicuSession {
        let now = Date()
        return VicuSession(
            accessToken: "at-\(userID)",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt-\(userID)",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: userID,
            displayName: userID,
            identities: [
                VicuLinkedIdentity(
                    id: identityID,
                    provider: provider.rawValue,
                    subject: "\(provider.rawValue)-\(identityID)",
                    env: environment.rawValue,
                    label: "\(provider.rawValue) ••0001",
                    createdAt: now,
                    lastLoginAt: now,
                    oauthConnected: oauthConnected
                )
            ]
        )
    }

    func testRefreshBlockedFromOverwritingOrClearingNewerSavedSession() async throws {
        let now = Date()
        let oldSession = VicuSession(
            accessToken: "at-old",
            accessExpiresAt: now.addingTimeInterval(-60),
            refreshToken: "rt-old",
            refreshExpiresAt: now.addingTimeInterval(3600),
            userID: "user-A",
            displayName: "A",
            identities: []
        )
        let newSession = VicuSession(
            accessToken: "at-new",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt-new",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "user-B",
            displayName: "B",
            identities: []
        )
        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let signer = VicuRequestSigner(keyStore: keyStore)

        let store200 = InMemoryVicuSessionStore(initialSession: oldSession)
        let transport200 = GatedRefreshTransport(
            refreshStatusCode: 200,
            refreshJSON: #"{"tokens":{"accessToken":"at-stale-refresh","refreshToken":"rt-stale-refresh"}}"#
        )
        let coord200 = VicuSessionCoordinator(
            sessionStore: store200,
            signer: signer,
            transport: transport200,
            baseURL: APIPaths.VicuServer.defaultBaseURL
        )
        let refreshTask200 = Task { try await coord200.refreshSessionSingleFlight() }
        await transport200.waitForRefreshStart()
        try await coord200.saveSession(newSession)
        await transport200.resumeRefresh()
        _ = try? await refreshTask200.value
        XCTAssertEqual(try store200.load()?.userID, "user-B")
        XCTAssertEqual(try store200.load()?.accessToken, "at-new")

        let store401 = InMemoryVicuSessionStore(initialSession: oldSession)
        let transport401 = GatedRefreshTransport(
            refreshStatusCode: 401,
            refreshJSON: #"{"code":"unauthenticated","message":"revoked"}"#
        )
        let coord401 = VicuSessionCoordinator(
            sessionStore: store401,
            signer: signer,
            transport: transport401,
            baseURL: APIPaths.VicuServer.defaultBaseURL
        )
        let invalidated = NSLockBox(false)
        await coord401.setSessionInvalidationHandler { invalidated.set(true) }

        let refreshTask401 = Task { try await coord401.refreshSessionSingleFlight() }
        await transport401.waitForRefreshStart()
        try await coord401.saveSession(newSession)
        await transport401.resumeRefresh()
        _ = try? await refreshTask401.value
        XCTAssertEqual(try store401.load()?.userID, "user-B")
        XCTAssertNotNil(try keyStore.loadSigningKey())
        XCTAssertFalse(invalidated.get(), "Stale 401 refresh from previous session generation must not invalidate new session")
    }

    func testVicuAuthClientLoginRevokesPreviousRefreshTokenAndSurfacesErrors() async throws {
        let now = Date()
        let previousSession = VicuSession(
            accessToken: "at-prev",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt-to-revoke",
            refreshExpiresAt: now.addingTimeInterval(3600),
            userID: "user-1",
            displayName: "U1",
            identities: []
        )
        let sessionStore = InMemoryVicuSessionStore(initialSession: previousSession)
        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let signer = VicuRequestSigner(keyStore: keyStore)
        let transport = PathRoutedConnectTransport()
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            baseURL: APIPaths.VicuServer.defaultBaseURL
        )
        let connect = VicuConnectTransport(
            baseURL: APIPaths.VicuServer.defaultBaseURL,
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let authClient = VicuAuthClient(connect: connect, keyStore: keyStore, sessionCoordinator: coordinator)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.loginWithAlpacaOAuth,
            statusCode: 200,
            json: """
            {
              "tokens": {"accessToken": "at-2", "refreshToken": "rt-2"},
              "user": {
                "id": "user-2",
                "displayName": "U2",
                "identities": [{"id": "id-2", "provider": "alpaca", "subject": "sub-2", "env": "paper", "label": "••2222", "oauthConnected": true}]
              }
            }
            """
        )

        let session2 = try await authClient.loginWithAlpacaOAuth(code: "c", state: "s", deviceName: "iPhone")
        XCTAssertEqual(session2.userID, "user-2")
        XCTAssertEqual(try sessionStore.load()?.refreshToken, "rt-2")

        for _ in 0..<40 {
            if await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Auth.logout) == 1 {
                break
            }
            try? await Task.sleep(for: .milliseconds(25))
        }
        let logoutCount = await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Auth.logout)
        XCTAssertEqual(logoutCount, 1, "Replacing an existing Vicu session must revoke its previous refresh token")

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.loginWithAlpacaOAuth,
            statusCode: 200,
            json: #"{"user":{"id":"user-3","displayName":"U3","identities":[]}}"#
        )
        do {
            _ = try await authClient.loginWithAlpacaOAuth(code: "c", state: "s", deviceName: "iPhone")
            XCTFail("Expected APIClientError.invalidResponse when tokens are missing")
        } catch let error as APIClientError {
            XCTAssertEqual(error, .invalidResponse)
        }
    }

    @MainActor
    func testReconnectCrossUserAndCrossEnvironmentClearsPriorUserState() async {
        let userB = makeSession(userID: "user-B", identityID: "id-B", provider: .alpaca, environment: .paper)
        let authSpy = SequentialAuthSpy(nextSession: userB)
        let oauth = CapturingOAuthCoordinator(outcomes: [
            .success(.authorized(code: "code-b", state: "alp-paper"))
        ])
        let services = AppServices.testing(vicuAuth: authSpy, oauthCoordinator: oauth)
        let app = AppModel(services: services)

        let userA = makeSession(userID: "user-A", identityID: "id-A", provider: .longbridge, environment: .live, oauthConnected: false)
        app.environment = .live
        app.vicuSession = userA
        app.connectionDiagnostics = ConnectionDiagnostics(
            environment: .live,
            endpoint: "https://api.vicu.trading",
            latencyMilliseconds: 12,
            httpStatusCode: 200,
            checkedAt: Date(),
            succeeded: true
        )
        app.credentialMessage = "Previous error"
        app.investmentThemesError = "Stale theme error"

        app.presentOAuthReconnectSheet(provider: .alpaca, targetEnvironment: .paper)
        let prompt = try? XCTUnwrap(app.oauthReconnectPrompt)
        XCTAssertNotNil(prompt)
        let result = await app.reconnectOAuth(prompt!)

        guard case .success(.paper) = result else {
            return XCTFail("Expected .success(.paper), got \(result)")
        }
        XCTAssertEqual(app.vicuSession?.userID, "user-B")
        XCTAssertEqual(app.environment, .paper)
        XCTAssertEqual(app.activeAccountContext?.identityID, "id-B")
        XCTAssertNil(app.connectionDiagnostics)
        XCTAssertNil(app.investmentThemesError)
    }

    @MainActor
    func testSignInWithBrokerOAuthPathsAndConcurrentGuard() async {
        let lbSession = makeSession(userID: "user-lb", identityID: "id-lb", provider: .longbridge, environment: .live)
        let authSpy = SequentialAuthSpy(nextSession: lbSession)
        let oauth = CapturingOAuthCoordinator(outcomes: [
            .success(.authorized(code: "lb-1", state: "lb-state")),
            .success(.cancelled),
            .failure(APIClientError.underlying("Web sheet denied"))
        ])
        let services = AppServices.testing(vicuAuth: authSpy, oauthCoordinator: oauth)
        let app = AppModel(services: services)
        app.environment = .paper

        let lbResult = await app.signInWithBrokerOAuth(.longbridge)
        XCTAssertEqual(lbResult, .success(.live))
        XCTAssertEqual(app.environment, .live)
        XCTAssertEqual(app.activeAccountContext?.brokerProvider, .longbridge)

        let cancelResult = await app.signInWithBrokerOAuth(.alpaca(.paper))
        XCTAssertEqual(cancelResult, .cancelled)

        let failResult = await app.signInWithBrokerOAuth(.alpaca(.paper))
        guard case .failure = failResult else {
            return XCTFail("Expected failure result, got \(failResult)")
        }

        let startsBeforeConcurrent = await authSpy.alpacaStartEnvs.count
        app.isOAuthAuthorizing = true
        let concurrentResult = await app.signInWithBrokerOAuth(.alpaca(.paper))
        app.isOAuthAuthorizing = false
        XCTAssertEqual(concurrentResult, .cancelled)
        let startsAfterConcurrent = await authSpy.alpacaStartEnvs.count
        XCTAssertEqual(startsAfterConcurrent, startsBeforeConcurrent)
    }

    @MainActor
    func testLongbridgePaperAccountPromptLifecycle() async {
        let paperSession = makeSession(userID: "user-lb-paper", identityID: "id-lb-paper", provider: .longbridge, environment: .paper)
        let liveSession = makeSession(userID: "user-lb-live", identityID: "id-lb-live", provider: .longbridge, environment: .live)
        let authSpy = SequentialAuthSpy(nextSession: paperSession)
        let oauth = CapturingOAuthCoordinator(outcomes: [
            .success(.authorized(code: "lb-paper", state: "lb-state")),
            .success(.authorized(code: "lb-live", state: "lb-state")),
            .success(.authorized(code: "lb-reconnect-paper", state: "lb-state")),
            .success(.authorized(code: "lb-reconnect-live", state: "lb-state"))
        ])
        let services = AppServices.testing(vicuAuth: authSpy, oauthCoordinator: oauth)
        let app = AppModel(services: services)

        app.presentBrokerConnectSheet()
        XCTAssertNotNil(app.brokerConnectPrompt)

        let paperResult = await app.signInWithBrokerOAuth(.longbridge)
        XCTAssertEqual(paperResult, .success(.paper))
        XCTAssertNil(app.brokerConnectPrompt)
        XCTAssertEqual(app.pendingPaperAccountPrompt?.provider, .longbridge)
        XCTAssertNil(app.paperAccountConnectedPrompt)

        app.flushPendingPaperAccountPrompt()
        XCTAssertNil(app.pendingPaperAccountPrompt)
        XCTAssertEqual(app.paperAccountConnectedPrompt?.provider, .longbridge)

        await authSpy.setNextSession(liveSession)
        let liveResult = await app.signInWithBrokerOAuth(.longbridge)
        XCTAssertEqual(liveResult, .success(.live))
        XCTAssertNil(app.pendingPaperAccountPrompt)
        XCTAssertNil(app.paperAccountConnectedPrompt)

        await authSpy.setNextSession(paperSession)
        app.presentOAuthReconnectSheet(provider: .longbridge, targetEnvironment: .live)
        let livePrompt = try? XCTUnwrap(app.oauthReconnectPrompt)
        XCTAssertNotNil(livePrompt)
        let reconnectPaperResult = await app.reconnectOAuth(livePrompt!)
        XCTAssertEqual(reconnectPaperResult, .success(.paper))
        XCTAssertEqual(app.pendingPaperAccountPrompt?.provider, .longbridge)
        app.flushPendingPaperAccountPrompt()
        XCTAssertEqual(app.paperAccountConnectedPrompt?.provider, .longbridge)

        await authSpy.setNextSession(liveSession)
        app.presentOAuthReconnectSheet(provider: .longbridge, targetEnvironment: .live)
        let secondLivePrompt = try? XCTUnwrap(app.oauthReconnectPrompt)
        XCTAssertNotNil(secondLivePrompt)
        let reconnectLiveResult = await app.reconnectOAuth(secondLivePrompt!)
        XCTAssertEqual(reconnectLiveResult, .success(.live))
        XCTAssertNil(app.pendingPaperAccountPrompt)
        XCTAssertNil(app.paperAccountConnectedPrompt)
    }

    @MainActor
    func testLogoutDeleteAccountAndInvalidationResetExpiredOrMissingContextState() async throws {
        let services = AppServices.testing(vicuAuth: SequentialAuthSpy(nextSession: makeSession(userID: "u", identityID: "i")))
        let app = AppModel(services: services)

        let expiredSession = makeSession(userID: "u-exp", identityID: "id-exp", provider: .alpaca, environment: .paper, oauthConnected: false)
        app.environment = .paper
        app.vicuSession = expiredSession
        app.recomputeActiveAccountContext()
        XCTAssertNil(app.activeAccountContext)
        app.connectionDiagnostics = ConnectionDiagnostics(
            environment: .paper,
            endpoint: "https://api.vicu.trading",
            latencyMilliseconds: 10,
            httpStatusCode: 200,
            checkedAt: Date(),
            succeeded: true
        )
        app.presentOAuthReconnectSheet(provider: .alpaca, targetEnvironment: .paper)

        await app.handleServerSessionInvalidated()
        XCTAssertNil(app.vicuSession)
        XCTAssertNil(app.oauthReconnectPrompt)
        XCTAssertNil(app.connectionDiagnostics)
        XCTAssertNotNil(app.credentialMessage)

        app.activateTestAccount(environment: .paper)
        app.presentOAuthReconnectSheet(provider: .alpaca, targetEnvironment: .paper)
        await app.logoutVicuSession()
        XCTAssertNil(app.vicuSession)
        XCTAssertNil(app.activeAccountContext)
        XCTAssertNil(app.oauthReconnectPrompt)
        XCTAssertNil(app.credentialMessage)

        app.activateTestAccount(environment: .paper)
        try await app.deleteVicuAccount()
        XCTAssertNil(app.vicuSession)
        XCTAssertNil(app.activeAccountContext)
    }

    @MainActor
    func testEnvironmentSwitchWithoutIdentityClearsAccountContext() async {
        let services = AppServices.testing()
        let app = AppModel(services: services)
        let now = Date()
        let alpaca1 = VicuLinkedIdentity(id: "alp-1", provider: "alpaca", subject: "s1", env: "paper", label: "••0001", createdAt: now, lastLoginAt: now, oauthConnected: true)
        app.vicuSession = VicuSession(
            accessToken: "at",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt",
            refreshExpiresAt: now.addingTimeInterval(3600),
            userID: "u-paper",
            displayName: "Paper",
            identities: [alpaca1]
        )
        app.environment = .paper
        app.recomputeActiveAccountContext()

        XCTAssertEqual(app.activeAccountContext?.identityID, "alp-1")

        await app.updateEnvironment(.live)
        XCTAssertEqual(app.environment, .live)
        XCTAssertNil(app.activeAccountContext)
        XCTAssertFalse(app.hasCredentials)
    }

    func testRetiredAPIKeyCleanupDeletesKeychainItemAndPersistsOneTimeFlag() {
        let testService = "com.starriv.vicu.alpaca.unit-test.\(UUID().uuidString)"
        let configStore = MemoryAppConfigurationStore()
        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: testService,
            kSecAttrAccount as String: "paper-key",
            kSecValueData as String: Data("secret".utf8)
        ]
        SecItemDelete(addQuery as CFDictionary)
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        XCTAssertEqual(addStatus, errSecSuccess)

        let cleanupStatus = RetiredAPIKeyCleanup.removeStoredKeys(
            service: testService,
            configurationStore: configStore
        )
        XCTAssertEqual(cleanupStatus, errSecSuccess)
        XCTAssertTrue(configStore.value(for: AppConfigurationKeys.Auth.didCleanupRetiredAPIKeys))

        let copyQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: testService,
            kSecReturnAttributes as String: true
        ]
        XCTAssertEqual(SecItemCopyMatching(copyQuery as CFDictionary, nil), errSecItemNotFound)

        let repeatStatus = RetiredAPIKeyCleanup.removeStoredKeys(
            service: testService,
            configurationStore: configStore
        )
        XCTAssertEqual(repeatStatus, errSecItemNotFound)
    }
}

private actor StubBrokerageService: BrokerageServicing {
    var results: [Result<BrokerageAccount, Error>]
    init(_ results: [Result<BrokerageAccount, Error>]) { self.results = results }

    func getPortfolio(context: ActiveAccountContext) async throws -> BrokeragePortfolio {
        BrokeragePortfolio(account: try results.removeFirst().get(), holdings: [])
    }
}

final class BrokerageAccountTests: XCTestCase {
    private func decode(_ json: String) throws -> BrokerageAccount {
        let response = try JSONDecoder().decode(GetPortfolioResponseDTO.self, from: Data(json.utf8))
        return try XCTUnwrap(response.account).toModel()
    }

    func testDecodesProto3JSONWithOmittedFields() throws {
        let account = try decode("""
        {"account":{"identityId":"id-1","provider":"BROKER_PROVIDER_LONGBRIDGE","env":"ACCOUNT_ENV_LIVE",
        "accountNumber":"LB001","currency":"hkd","netAssets":"1234.50","cash":"-10","buyingPower":"0",
        "longMarketValue":"1244.5","shortMarketValue":"0","unrealizedProfitLoss":"-3.21","canTrade":true},
        "holdings":[{"symbol":"AAPL"}]}
        """)
        XCTAssertEqual(account.provider, .longbridge)
        XCTAssertEqual(account.environment, .live)
        XCTAssertEqual(account.currency, "HKD")
        XCTAssertEqual(account.netAssets, Decimal(string: "1234.50"))
        XCTAssertEqual(account.cash, -10)
        XCTAssertEqual(account.buyingPower, 0)
        XCTAssertNil(account.dayProfitLoss, "an omitted amount stays unknown, not zero")
        XCTAssertNil(account.initialMargin)
        XCTAssertFalse(account.hasMargin)
        XCTAssertTrue(account.canTrade)
    }

    func testOmittedCanTradeAndCurrencyFallBack() throws {
        let account = try decode(#"{"account":{"provider":"BROKER_PROVIDER_ALPACA","env":"ACCOUNT_ENV_PAPER","maintenanceMargin":"5"}}"#)
        XCTAssertEqual(account.provider, .alpaca)
        XCTAssertEqual(account.environment, .paper)
        XCTAssertEqual(account.currency, "USD")
        XCTAssertFalse(account.canTrade)
        XCTAssertTrue(account.hasMargin)
    }

    func testSignedMoney() {
        XCTAssertEqual(AccountMoney.signed(Decimal(string: "312.4"), currency: "USD"), "+$312.40")
        XCTAssertEqual(AccountMoney.signed(Decimal(string: "-1205.88"), currency: "USD"), "\u{2212}$1,205.88")
        XCTAssertEqual(AccountMoney.signed(0, currency: "USD"), "$0.00")
        XCTAssertEqual(AccountMoney.signed(nil, currency: "USD"), AppFormatter.placeholder)
    }

    private func account(_ identityID: String, netAssets: Decimal) -> BrokerageAccount {
        BrokerageAccount(
            identityID: identityID, provider: .alpaca, environment: .paper, accountNumber: "PA1", currency: "USD",
            netAssets: netAssets, cash: nil, buyingPower: nil, longMarketValue: nil, shortMarketValue: nil,
            dayProfitLoss: nil, unrealizedProfitLoss: nil, initialMargin: nil, maintenanceMargin: nil, canTrade: true
        )
    }

    private func context(_ identityID: String) -> ActiveAccountContext {
        ActiveAccountContext(
            environment: .paper, brokerProvider: .alpaca, identityID: identityID,
            brokerAccountID: identityID, displayLabel: "••"
        )
    }

    @MainActor
    func testStoreKeepsDataOnFailedRefreshAndReportsTheError() async {
        let store = AccountStore()
        let service = StubBrokerageService([
            .success(account("a", netAssets: 100)),
            .failure(URLError(.notConnectedToInternet)),
        ])
        let first = await store.load(context: context("a"), service: service)
        XCTAssertNil(first)
        XCTAssertEqual(store.account?.netAssets, 100)

        let second = await store.load(context: context("a"), service: service)
        XCTAssertNotNil(second)
        XCTAssertEqual(store.account?.netAssets, 100)
        XCTAssertFalse(store.loadFailed)
    }

    @MainActor
    func testStoreFirstFailureShowsRetryAndNewAccountClearsOldData() async {
        let store = AccountStore()
        let service = StubBrokerageService([
            .failure(URLError(.timedOut)),
            .success(account("a", netAssets: 100)),
            .failure(URLError(.timedOut)),
        ])
        let reported = await store.load(context: context("a"), service: service)
        XCTAssertNil(reported, "with nothing on screen the page shows the retry view instead of a toast")
        XCTAssertTrue(store.loadFailed)

        await store.load(context: context("a"), service: service)
        XCTAssertEqual(store.account?.netAssets, 100)

        await store.load(context: context("b"), service: service)
        XCTAssertNil(store.account, "another account's data is never shown")
        XCTAssertTrue(store.loadFailed)
    }
}

private struct UnusedBrokerRPC: BrokerRPCPosting {
    func post<Request: Encodable & Sendable, Response: Decodable & Sendable>(
        path: String, body: Request, context: ActiveAccountContext, retryOnStaleConnection: Bool
    ) async throws -> Response {
        throw URLError(.unsupportedURL)
    }
}

extension BrokerCoreServices {
    static func stub(rpc: any BrokerRPCPosting = UnusedBrokerRPC()) -> BrokerCoreServices {
        BrokerCoreServices(rpc: rpc, trading: RecordingWatchlistTradingSpy())
    }
}

final class BrokerModuleTests: XCTestCase {
    func testDecodesLongbridgeFunds() throws {
        let json = #"""
        {"funds":{"currency":"usd","cashBalances":[{"currency":"USD","available":"31420.55","frozen":"1200","settling":"2310","withdrawable":"30220.55"},{"currency":"HKD","available":"83560"},{"available":"1"}],
        "riskLevel":"LONGBRIDGE_RISK_LEVEL_WARNING","marginCall":"0","financingLimit":"50000","financingRemaining":"38000"}}
        """#
        let funds = try XCTUnwrap(JSONDecoder().decode(GetLongbridgeFundsResponseDTO.self, from: Data(json.utf8)).funds).toModel()
        XCTAssertEqual(funds.currency, "USD")
        XCTAssertEqual(funds.cashBalances.map(\.currency), ["USD", "HKD"], "a balance without a currency is dropped")
        XCTAssertEqual(funds.cashBalances.first?.frozen, 1200)
        XCTAssertNil(funds.cashBalances.last?.frozen)
        XCTAssertEqual(funds.riskLevel, .warning)
        XCTAssertEqual(funds.financingUsed, 12000)
    }

    func testUnknownRiskLevelAndMissingFinancingStayUnknown() throws {
        let funds = try XCTUnwrap(JSONDecoder().decode(GetLongbridgeFundsResponseDTO.self, from: Data(#"{"funds":{"riskLevel":"LONGBRIDGE_RISK_LEVEL_UNSPECIFIED","financingLimit":"100"}}"#.utf8)).funds).toModel()
        XCTAssertNil(funds.riskLevel)
        XCTAssertNil(funds.financingUsed)
        XCTAssertTrue(funds.cashBalances.isEmpty)
    }

    func testAlpacaAccountIDIsShortenedInTheMiddle() {
        XCTAssertEqual(AlpacaAccountSection.shortID("ee008a1e-5d3c-4f6a-9b1e-8f2c4d286c9d"), "ee008a1e…286c9d")
        XCTAssertEqual(AlpacaAccountSection.shortID("short-id"), "short-id")
    }

    @MainActor
    func testSectionStoreFailsAloneAndKeepsDataOnRefreshFailure() async {
        final class Box: @unchecked Sendable { var results: [Result<Int, Error>] = [] }
        let box = Box()
        box.results = [.failure(URLError(.timedOut)), .success(1), .failure(URLError(.timedOut))]
        let store = BrokerSectionStore<Int> { try box.results.removeFirst().get() }

        await store.load()
        XCTAssertTrue(store.failed)
        XCTAssertNil(store.value)

        await store.retry()
        XCTAssertFalse(store.failed)
        XCTAssertEqual(store.value, 1)

        await store.load()
        XCTAssertEqual(store.value, 1)
        XCTAssertFalse(store.failed)
    }

    @MainActor
    func testBrokerSectionHidesWhenItsFlagIsOff() {
        let context = ActiveAccountContext(
            environment: .live, brokerProvider: .longbridge, identityID: "id-lb",
            brokerAccountID: "LB1", displayLabel: "••LB1"
        )
        let session = LongbridgeModule().makeSession(for: context, core: .stub())
        XCTAssertNotNil(session.content(for: .accountDetail, isEnabled: { _ in true }))
        XCTAssertNil(session.content(for: .accountDetail, isEnabled: { $0 != .longbridgeFunds }))

        let off = BrokerCatalog(modules: [LongbridgeModule()], flags: LocalFeatureFlags(off: [.longbridgeFunds]))
        XCTAssertFalse(off.isEnabled(.longbridgeFunds, for: .longbridge))
        XCTAssertTrue(BrokerCatalog.app.isEnabled(.alpacaAccountDetails, for: .alpaca))
        XCTAssertFalse(BrokerCatalog.app.isEnabled(.alpacaAccountDetails, for: .longbridge))
    }

    @MainActor
    func testOnlyLongbridgeEstimatesOrderLimits() async {
        XCTAssertTrue(BrokerCatalog.app.isEnabled(.orderLimits, for: .longbridge))
        XCTAssertFalse(BrokerCatalog.app.isEnabled(.orderLimits, for: .alpaca))

        let context = ActiveAccountContext(
            environment: .paper, brokerProvider: .alpaca, identityID: "id-al",
            brokerAccountID: "AL1", displayLabel: "••AL1"
        )
        let session = AlpacaModule().makeSession(for: context, core: .stub())
        do {
            _ = try await session.orderLimits(symbol: "AAPL", side: .buy, price: 100)
            XCTFail("Alpaca must not estimate order limits")
        } catch {}
    }

    @MainActor
    func testLongbridgeSessionOrderLimitsRoundTripAndErrorPropagation() async throws {
        let context = ActiveAccountContext(
            environment: .live, brokerProvider: .longbridge, identityID: "id-lb",
            brokerAccountID: "LB1", displayLabel: "••LB1"
        )
        let rpc = RecordingOrderLimitsBrokerRPC()
        let session = LongbridgeModule().makeSession(for: context, core: .stub(rpc: rpc))
        let limits = try await session.orderLimits(symbol: "TSLA", side: .buy, price: Decimal(string: "250.5")!)
        XCTAssertEqual(limits, BrokerOrderLimits(maxCashBuyQuantity: 10, maxMarginBuyQuantity: 35, maxShortQuantity: nil))
        let lastPath = await rpc.lastPath
        XCTAssertEqual(lastPath, LongbridgeAPIPaths.estimateOrderLimits)

        await rpc.setFailure(APIClientError.emptyResponse)
        do {
            _ = try await session.orderLimits(symbol: "TSLA", side: .sell, price: 250)
            XCTFail("expected error to propagate")
        } catch {}
    }

    func testDecodesBrokerageInstrumentDTO() throws {
        let json = #"""
        {"instrument":{"symbol":"AAPL","name":"Apple Inc.","exchange":"NASDAQ","assetClass":"ASSET_CLASS_EQUITY","active":true}}
        """#
        let dto = try JSONDecoder().decode(GetInstrumentResponseDTO.self, from: Data(json.utf8))
        let asset = try XCTUnwrap(dto.instrument).toAlpacaAsset()
        XCTAssertEqual(asset.symbol, "AAPL")
        XCTAssertEqual(asset.name, "Apple Inc.")
        XCTAssertEqual(asset.exchange, "NASDAQ")
        XCTAssertEqual(asset.assetClass, "us_equity")
        XCTAssertEqual(asset.status, "active")
        XCTAssertEqual(asset.tradable, true)
        XCTAssertNil(asset.marginable)
        XCTAssertNil(asset.shortable)
        XCTAssertNil(asset.fractionable)

        let delisted = try JSONDecoder().decode(
            GetInstrumentResponseDTO.self,
            from: Data(#"{"instrument":{"symbol":"OLD","name":"Old Co.","assetClass":"ASSET_CLASS_EQUITY"}}"#.utf8)
        )
        let old = try XCTUnwrap(delisted.instrument).toAlpacaAsset()
        XCTAssertEqual(old.tradable, false)
        XCTAssertEqual(old.status, "inactive")
    }
}

private actor RecordingOrderLimitsBrokerRPC: BrokerRPCPosting {
    private(set) var lastPath: String?
    private var failure: Error?

    func setFailure(_ error: Error?) {
        failure = error
    }

    func post<Request: Encodable & Sendable, Response: Decodable & Sendable>(
        path: String,
        body: Request,
        context: ActiveAccountContext,
        retryOnStaleConnection: Bool
    ) async throws -> Response {
        lastPath = path
        if let failure {
            throw failure
        }
        let json = #"{"limits":{"maxCashBuyQty":"10","maxMarginBuyQty":"35"}}"#
        return try JSONDecoder().decode(Response.self, from: Data(json.utf8))
    }
}

struct FixedBrokerageService: BrokerageServicing {
    var holdings: [Holding] = []

    func getPortfolio(context: ActiveAccountContext) async throws -> BrokeragePortfolio {
        BrokeragePortfolio(
            account: BrokerageAccount(
                identityID: context.identityID, provider: context.brokerProvider, environment: context.environment,
                accountNumber: "", currency: "USD", netAssets: nil, cash: nil, buyingPower: nil,
                longMarketValue: nil, shortMarketValue: nil, dayProfitLoss: nil, unrealizedProfitLoss: nil,
                initialMargin: nil, maintenanceMargin: nil, canTrade: true
            ),
            holdings: holdings
        )
    }
}

final class HoldingTests: XCTestCase {
    private func decodeHoldings(_ json: String) throws -> [Holding] {
        let response = try JSONDecoder().decode(GetPortfolioResponseDTO.self, from: Data(json.utf8))
        return (response.holdings ?? []).compactMap { $0.toModel() }
    }

    func testMapsCoreHoldingToTheAppModel() throws {
        let holdings = try decodeHoldings(#"""
        {"holdings":[
          {"symbol":"AAPL","assetClass":"ASSET_CLASS_EQUITY","market":"US","side":"HOLDING_SIDE_LONG","quantity":"10","availableQuantity":"8",
           "averageCost":"150","multiplier":"1","lastPrice":"200","previousClose":"190","marketValue":"2000","costBasis":"1500",
           "unrealizedProfitLoss":"500","unrealizedProfitLossRatio":"0.3333","dayProfitLoss":"100","dayChangeRatio":"0.0526"},
          {"symbol":"AAPL261218C00200000","assetClass":"ASSET_CLASS_OPTION","side":"HOLDING_SIDE_SHORT","quantity":"-2",
           "multiplier":"100","previousClose":"5","marketValue":"-1100","dayProfitLoss":"-100"},
          {"symbol":"NVDA","quantity":"10","averageCost":"210","previousClose":"200","lastPrice":"220","marketValue":"2200","dayProfitLoss":"100"},
          {"symbol":"700.HK","market":"HK","currency":"hkd","quantity":"100"},
          {"quantity":"1"}
        ]}
        """#)
        XCTAssertEqual(holdings.map(\.symbol), ["AAPL", "AAPL261218C00200000", "NVDA", "700.HK"], "a holding without a symbol is dropped")

        let stock = holdings[0]
        XCTAssertEqual(stock.assetClass, "us_equity")
        XCTAssertEqual(stock.side, "long")
        XCTAssertNil(stock.exchange)
        XCTAssertEqual(stock.quantityAvailable, "8")
        XCTAssertEqual(stock.averageEntryPrice, "150")
        XCTAssertEqual(stock.unrealizedIntradayPL, "100")
        XCTAssertEqual(stock.changeToday, "0.0526")
        XCTAssertEqual(stock.id, "AAPL")
        XCTAssertTrue(stock.isUSMarketTradable)

        let option = holdings[1]
        XCTAssertEqual(option.assetCategory, .option)
        XCTAssertEqual(option.side, "short")
        XCTAssertEqual(NumberParser.decimal(from: option.unrealizedIntradayPLPC), Decimal(string: "-0.1"),
                       "today's P&L over the value at the previous close, contracts times 100")

        XCTAssertEqual(NumberParser.decimal(from: holdings[2].unrealizedIntradayPLPC), Decimal(100) / Decimal(2100))

        XCTAssertEqual(stock.currencyCode, "USD", "no currency means the USD every older cache used")
        XCTAssertEqual(holdings[3].currency, "HKD")
        XCTAssertEqual(holdings.inCurrency("usd").map(\.symbol), ["AAPL", "AAPL261218C00200000", "NVDA"],
                       "totals leave out a holding they could only add with a made-up rate")
        XCTAssertEqual(holdings[3].exchange, "HK")
        XCTAssertFalse(holdings[3].isUSMarketTradable)

        let blankHoldings = try decodeHoldings(#"""
        {"holdings":[{"symbol":"MSFT","currency":"   ","quantity":"","availableQuantity":" ","averageCost":"","marketValue":""}]}
        """#)
        let blank = try XCTUnwrap(blankHoldings.first)
        XCTAssertNil(blank.currency)
        XCTAssertEqual(blank.currencyCode, "USD")
        XCTAssertNil(blank.quantity)
        XCTAssertNil(blank.quantityAvailable)
        XCTAssertNil(blank.averageEntryPrice)
        XCTAssertNil(blank.marketValue)
    }

    func testOpenPositionComesFromCoreHoldings() async throws {
        let holdings = try decodeHoldings(#"{"holdings":[{"symbol":"MSFT","quantity":"3"},{"symbol":"NVDA","quantity":"1"}]}"#)
        let gateway = VicuTradingBrokerAdapter(
            trading: RecordingWatchlistTradingSpy(),
            brokerage: FixedBrokerageService(holdings: holdings)
        )
        let context = ActiveAccountContext(
            environment: .live, brokerProvider: .longbridge, identityID: "id", brokerAccountID: "LB", displayLabel: "••"
        )
        let positions = try await gateway.fetchPositions(context: context)
        XCTAssertEqual(positions.count, 2)
        let found = try await gateway.fetchOpenPosition(symbolOrAssetID: " nvda ", context: context)
        XCTAssertEqual(found?.symbol, "NVDA")
        let missing = try await gateway.fetchOpenPosition(symbolOrAssetID: "TSLA", context: context)
        XCTAssertNil(missing)
    }
}

private actor ScriptedBrokerageService: BrokerageServicing {
    private var replies: [(delay: UInt64, result: Result<BrokerageAccount, Error>)]
    private(set) var calls = 0

    init(_ replies: [(delay: UInt64, result: Result<BrokerageAccount, Error>)]) {
        self.replies = replies
    }

    func getPortfolio(context: ActiveAccountContext) async throws -> BrokeragePortfolio {
        calls += 1
        let reply = replies.removeFirst()
        try await Task.sleep(nanoseconds: reply.delay)
        return BrokeragePortfolio(account: try reply.result.get(), holdings: [])
    }
}

@MainActor
final class AccountStoreTests: XCTestCase {
    private let context = ActiveAccountContext(
        environment: .live, brokerProvider: .alpaca, identityID: "id", brokerAccountID: "A", displayLabel: "••"
    )

    private func account(cash: Decimal) -> BrokerageAccount {
        BrokerageAccount(
            identityID: "id", provider: .alpaca, environment: .live, accountNumber: "A", currency: "USD",
            netAssets: nil, cash: cash, buyingPower: nil, longMarketValue: nil, shortMarketValue: nil,
            dayProfitLoss: nil, unrealizedProfitLoss: nil, initialMargin: nil, maintenanceMargin: nil, canTrade: true
        )
    }

    func testAnOlderSlowerLoadDoesNotReplaceANewerOne() async {
        let service = ScriptedBrokerageService([
            (delay: 200_000_000, result: .success(account(cash: 1))),
            (delay: 0, result: .success(account(cash: 2))),
        ])
        let store = AccountStore()
        async let first = store.load(context: context, service: service)
        try? await Task.sleep(nanoseconds: 20_000_000)
        await store.load(context: context, service: service)
        _ = await first
        XCTAssertEqual(store.account?.cash, 2)
    }

    func testRetryGoesBackToLoadingAndAppliedAccountShowsAtOnce() async {
        let service = ScriptedBrokerageService([
            (delay: 0, result: .failure(URLError(.notConnectedToInternet))),
            (delay: 0, result: .success(account(cash: 3))),
        ])
        let store = AccountStore()
        await store.load(context: context, service: service)
        XCTAssertTrue(store.loadFailed)
        await store.load(context: context, service: service)
        XCTAssertFalse(store.loadFailed)
        XCTAssertEqual(store.account?.cash, 3)

        store.apply(account(cash: 4), identityID: "id")
        XCTAssertEqual(store.account?.cash, 4)
    }

    func testRefreshFailureWithDataOnScreenIsReturned() async {
        let service = ScriptedBrokerageService([
            (delay: 0, result: .success(account(cash: 5))),
            (delay: 0, result: .failure(URLError(.timedOut))),
        ])
        let store = AccountStore()
        await store.load(context: context, service: service)
        let error = await store.load(context: context, service: service)
        XCTAssertNotNil(error)
        XCTAssertEqual(store.account?.cash, 5)
    }

    func testActiveLoadIgnoresLatePassiveApplyAndHandlesCancellation() async {
        let service = ScriptedBrokerageService([
            (delay: 120_000_000, result: .success(account(cash: 10))),
            (delay: 50_000_000, result: .failure(CancellationError())),
        ])
        let store = AccountStore()
        let staleStartedAt = Date().addingTimeInterval(-5)

        async let activeLoad = store.load(context: context, service: service)
        try? await Task.sleep(nanoseconds: 20_000_000)
        store.apply(account(cash: 99), identityID: context.identityID, requestedAt: staleStartedAt)
        _ = await activeLoad
        XCTAssertEqual(store.account?.cash, 10)

        store.apply(account(cash: 1), identityID: context.identityID, requestedAt: staleStartedAt)
        XCTAssertEqual(store.account?.cash, 10)

        let other = ActiveAccountContext(
            environment: .live, brokerProvider: .alpaca, identityID: "id-2", brokerAccountID: "B", displayLabel: "••"
        )
        await store.load(context: other, service: service)
        XCTAssertTrue(store.loadFailed)
    }
}

extension AccountStoreTests {
    func testLeavingThePageMidLoadShowsNoErrorAndResetKeepsLoadsCounted() async {
        let service = ScriptedBrokerageService([
            (delay: 5_000_000_000, result: .success(account(cash: 1))),
            (delay: 300_000_000, result: .success(account(cash: 2))),
        ])
        let store = AccountStore()
        let page = Task { await store.load(context: context, service: service) }
        try? await Task.sleep(nanoseconds: 20_000_000)
        page.cancel()
        _ = await page.value
        XCTAssertFalse(store.loadFailed, "a load cancelled with its page is not a failure")

        let running = Task { await store.load(context: context, service: service) }
        try? await Task.sleep(nanoseconds: 20_000_000)
        store.reset()
        _ = await running.value
        let fresh = Task { await store.load(context: context, service: ScriptedBrokerageService([
            (delay: 200_000_000, result: .success(account(cash: 3))),
        ])) }
        try? await Task.sleep(nanoseconds: 20_000_000)
        store.apply(account(cash: 9), identityID: "id")
        _ = await fresh.value
        XCTAssertEqual(store.account?.cash, 3)
    }
}

@MainActor
final class BrokerSectionStoreTests: XCTestCase {
    func testConcurrentLoadsShareOneRequestAndRefreshErrorsAreReturned() async {
        let counter = CallCounter()
        let store = BrokerSectionStore<Int> {
            let call = await counter.next()
            try await Task.sleep(nanoseconds: 50_000_000)
            if call > 1 { throw URLError(.timedOut) }
            return 7
        }
        async let a = store.load()
        async let b = store.load()
        _ = await (a, b)
        let calls = await counter.count
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(store.value, 7)

        let error = await store.load()
        XCTAssertNotNil(error, "a failed refresh with a value on screen reports its error")
        XCTAssertEqual(store.value, 7)
        XCTAssertFalse(store.failed)
    }

    func testCancellationMarksFailedOnInitialLoadButSessionCancelStaysClean() async {
        let store = BrokerSectionStore<Int> {
            throw CancellationError()
        }
        await store.load()
        XCTAssertTrue(store.failed)

        let runtime = BrokerRuntime(catalog: .app, core: .stub())
        let ctx1 = ActiveAccountContext(
            environment: .live, brokerProvider: .longbridge, identityID: "id-lb-1",
            brokerAccountID: "LB1", displayLabel: "••"
        )
        runtime.activate(ctx1)
        let lbSession = runtime.session as? LongbridgeBrokerSession
        XCTAssertNotNil(lbSession)

        let loadTask = Task { await runtime.session?.loadIfNeeded(.accountDetail) }
        await Task.yield()
        runtime.activate(nil)
        await loadTask.value
        XCTAssertNil(lbSession?.funds.value)
        XCTAssertFalse(lbSession?.funds.failed ?? true)
    }
}

final class GuestModeTests: XCTestCase {
    @MainActor
    private final class StubGuestOAuthCoordinator: AlpacaOAuthCoordinating {
        let code: String
        let state: String

        init(code: String = "code-1", state: String = "state-1") {
            self.code = code
            self.state = state
        }

        func authenticate(authorizeURL: URL, expectedState: String) async throws -> AlpacaOAuthWebResult {
            .authorized(code: code, state: expectedState)
        }
    }

    private func makeGuestSession(userID: String = "u-guest", refreshToken: String = "rt-guest") -> VicuSession {
        let now = Date()
        return VicuSession(
            accessToken: "at-\(userID)",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: refreshToken,
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: userID,
            displayName: "Guest",
            identities: [
                VicuLinkedIdentity(
                    id: "id-\(userID)",
                    provider: "guest",
                    subject: "sub-\(userID)",
                    env: "",
                    label: "",
                    createdAt: now,
                    lastLoginAt: now,
                    oauthConnected: false
                )
            ]
        )
    }

    @MainActor
    func testGuestCredentialGateStateBootstrapLogoutAndDeleteAccount() async throws {
        let guestSession = makeGuestSession()
        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let sessionStore = InMemoryVicuSessionStore(initialSession: guestSession)
        let transport = PathRoutedConnectTransport()
        let signer = VicuRequestSigner(keyStore: keyStore)
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            baseURL: APIPaths.VicuServer.defaultBaseURL
        )
        let connect = VicuConnectTransport(
            baseURL: APIPaths.VicuServer.defaultBaseURL,
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let authClient = VicuAuthClient(connect: connect, keyStore: keyStore, sessionCoordinator: coordinator)
        let services = AppServices.testing(
            vicuAuth: authClient,
            vicuSessionStore: sessionStore,
            deviceKeyStore: keyStore,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let app = AppModel(services: services)

        XCTAssertEqual(app.credentialGateState, .loading)
        await app.bootstrap()

        XCTAssertEqual(app.credentialGateState, .unlocked)
        XCTAssertTrue(app.isGuestSession)
        XCTAssertTrue(app.canBrowseMarkets)
        XCTAssertFalse(app.hasCredentials)
        XCTAssertNil(app.activeAccountContext)
        XCTAssertEqual(app.selectedTab, .markets)

        await app.logoutVicuSession()
        XCTAssertEqual(app.credentialGateState, .requiresCredentials)
        XCTAssertFalse(app.isGuestSession)
        XCTAssertFalse(app.canBrowseMarkets)
        XCTAssertNil(try sessionStore.load())
        XCTAssertNil(try keyStore.loadSigningKey())

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.startGuestSession,
            statusCode: 200,
            json: #"{"tokens":{"accessToken":"at-g2","refreshToken":"rt-g2"},"user":{"id":"u-g2","displayName":"Guest","identities":[{"id":"id-g2","provider":"guest","subject":"sub2","oauthConnected":false}]}}"#
        )
        let started = await app.startGuestSession()
        XCTAssertTrue(started)
        XCTAssertEqual(app.credentialGateState, .unlocked)
        XCTAssertNotNil(try keyStore.loadSigningKey())

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.deleteAccount,
            statusCode: 200,
            json: #"{}"#
        )
        try await app.deleteVicuAccount()
        XCTAssertEqual(app.credentialGateState, .requiresCredentials)
        XCTAssertFalse(app.isGuestSession)
        XCTAssertNil(try sessionStore.load())
        XCTAssertNil(try keyStore.loadSigningKey())
    }

    @MainActor
    func testRequireBrokerAccountConnectVsExpiredReconnect() {
        let app = AppModel(services: .testing())

        app.vicuSession = makeGuestSession()
        app.recomputeActiveAccountContext()
        XCTAssertTrue(app.isGuestSession)

        XCTAssertFalse(app.requireBrokerAccount())
        let firstPrompt = app.brokerConnectPrompt
        XCTAssertNotNil(firstPrompt)
        XCTAssertNil(app.oauthReconnectPrompt)

        XCTAssertFalse(app.requireBrokerAccount())
        XCTAssertEqual(app.brokerConnectPrompt?.id, firstPrompt?.id)

        app.brokerConnectPrompt = nil
        let now = Date()
        app.environment = .paper
        app.vicuSession = VicuSession(
            accessToken: "at",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "user-1",
            displayName: "User",
            identities: [
                VicuLinkedIdentity(
                    id: "id-exp",
                    provider: "alpaca",
                    subject: "acct-1",
                    env: "paper",
                    label: "••1111",
                    createdAt: now,
                    lastLoginAt: now,
                    oauthConnected: false
                )
            ]
        )
        app.recomputeActiveAccountContext()
        XCTAssertFalse(app.requireBrokerAccount())
        XCTAssertNotNil(app.oauthReconnectPrompt)
        XCTAssertNil(app.brokerConnectPrompt)

        app.dismissOAuthReconnectSheet()
        app.vicuSession = VicuSession(
            accessToken: "at",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "user-1",
            displayName: "User",
            identities: [
                VicuLinkedIdentity(
                    id: "id-ok",
                    provider: "alpaca",
                    subject: "acct-1",
                    env: "paper",
                    label: "••1111",
                    createdAt: now,
                    lastLoginAt: now,
                    oauthConnected: true
                )
            ]
        )
        app.recomputeActiveAccountContext()
        XCTAssertTrue(app.requireBrokerAccount())
        XCTAssertNil(app.brokerConnectPrompt)
        XCTAssertNil(app.oauthReconnectPrompt)
    }

    @MainActor
    func testGuestToBrokerOAuthTransitionRotatesKeyLogsOutGuestWithoutAuthHeaderAndPreservesTab() async throws {
        let keyStore = InMemoryDeviceKeyStore()
        let sessionStore = InMemoryVicuSessionStore()
        let transport = PathRoutedConnectTransport()
        let signer = VicuRequestSigner(keyStore: keyStore)
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            baseURL: APIPaths.VicuServer.defaultBaseURL
        )
        let connect = VicuConnectTransport(
            baseURL: APIPaths.VicuServer.defaultBaseURL,
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let authClient = VicuAuthClient(connect: connect, keyStore: keyStore, sessionCoordinator: coordinator)
        let oauth = StubGuestOAuthCoordinator(code: "auth-code", state: "st-1")
        let services = AppServices.testing(
            vicuAuth: authClient,
            vicuSessionStore: sessionStore,
            deviceKeyStore: keyStore,
            signer: signer,
            sessionCoordinator: coordinator,
            oauthCoordinator: oauth
        )
        let app = AppModel(services: services)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.startGuestSession,
            statusCode: 200,
            json: #"{"tokens":{"accessToken":"at-guest","refreshToken":"rt-guest"},"user":{"id":"u-guest","displayName":"Guest","identities":[{"id":"id-guest","provider":"guest","subject":"sub-g","oauthConnected":false}]}}"#
        )
        let guestStarted = await app.startGuestSession()
        XCTAssertTrue(guestStarted)

        let guestKeyID = try XCTUnwrap(try keyStore.loadSigningKey()?.keyID)
        let guestScopeID = try XCTUnwrap(app.pageCacheScopeID)
        XCTAssertTrue(guestScopeID.hasPrefix("guest."))
        app.cachedMarketOverview = MarketOverview(
            clock: AlpacaMarketClock(
                timestamp: "2026-12-10T15:00:00Z",
                isMarketDay: true,
                isOpen: true,
                nextOpen: nil,
                nextClose: nil,
                phase: "open",
                phaseUntil: nil
            ),
            calendar: [],
            overnightCalendar: [],
            indexQuotes: [],
            gainers: [],
            losers: [],
            mostActive: []
        )
        XCTAssertFalse(app.requireBrokerAccount())
        XCTAssertNotNil(app.brokerConnectPrompt)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.startAlpacaOAuth,
            statusCode: 200,
            json: #"{"authorizeUrl":"https://app.alpaca.markets/oauth/authorize?state=alp-1","state":"alp-1"}"#
        )
        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.loginWithAlpacaOAuth,
            statusCode: 200,
            json: #"{"tokens":{"accessToken":"at-broker","refreshToken":"rt-broker"},"user":{"id":"u-broker","displayName":"Trader","identities":[{"id":"id-alp","provider":"alpaca","subject":"acct-9","env":"paper","label":"••9999","oauthConnected":true}]}}"#
        )

        let result = await app.signInWithBrokerOAuth(.alpaca(.paper))
        XCTAssertEqual(result, .success(.paper))

        let newKeyID = try XCTUnwrap(try keyStore.loadSigningKey()?.keyID)
        XCTAssertNotEqual(newKeyID, guestKeyID)

        for _ in 0..<40 {
            if await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Auth.logout) == 1 {
                break
            }
            try? await Task.sleep(for: .milliseconds(25))
        }
        let logoutRequests = await transport.requests(forPathSuffix: APIPaths.VicuServer.Auth.logout)
        XCTAssertEqual(logoutRequests.count, 1)
        let logoutReq = try XCTUnwrap(logoutRequests.first)
        XCTAssertNil(logoutReq.value(forHTTPHeaderField: "Authorization"))
        let bodyJSON = try XCTUnwrap(
            logoutReq.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        )
        XCTAssertEqual(bodyJSON["refreshToken"] as? String, "rt-guest")

        XCTAssertFalse(app.isGuestSession)
        XCTAssertTrue(app.hasCredentials)
        XCTAssertNotNil(app.activeAccountContext)
        XCTAssertNil(app.brokerConnectPrompt)
        XCTAssertEqual(app.selectedTab, .markets)
        XCTAssertNotEqual(app.pageCacheScopeID, guestScopeID)
        XCTAssertFalse(app.pageCacheScopeID?.hasPrefix("guest.") ?? true)
        XCTAssertNil(app.cachedMarketOverview)
    }

    func testGuestCacheScopeIsolation() {
        let g1 = ActiveAccountContext.guestMarket(userID: "u1")
        let g2 = ActiveAccountContext.guestMarket(userID: "u2")
        let liveBroker = ActiveAccountContext(
            environment: .live,
            brokerProvider: .alpaca,
            identityID: g1.identityID,
            brokerAccountID: "",
            displayLabel: ""
        )
        let paperBroker = ActiveAccountContext(
            environment: .paper,
            brokerProvider: .alpaca,
            identityID: g1.identityID,
            brokerAccountID: "",
            displayLabel: ""
        )

        XCTAssertTrue(g1.cacheScopeID.hasPrefix("guest."))
        XCTAssertTrue(g2.cacheScopeID.hasPrefix("guest."))
        XCTAssertNotEqual(g1.cacheScopeID, g2.cacheScopeID)
        XCTAssertNotEqual(g1.cacheScopeID, liveBroker.cacheScopeID)
        XCTAssertNotEqual(g1.cacheScopeID, paperBroker.cacheScopeID)
    }

    @MainActor
    func testGuestHandleServerOAuthReconnectRequiredAndCoordinatorDispatch() async throws {
        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let sessionStore = InMemoryVicuSessionStore(initialSession: makeGuestSession(userID: "u-g1"))
        let transport = PathRoutedConnectTransport()
        let signer = VicuRequestSigner(keyStore: keyStore)
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            baseURL: APIPaths.VicuServer.defaultBaseURL
        )
        let connect = VicuConnectTransport(
            baseURL: APIPaths.VicuServer.defaultBaseURL,
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator
        )

        let services = AppServices.testing(
            vicuSessionStore: sessionStore,
            deviceKeyStore: keyStore,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let app = AppModel(services: services)
        await app.bootstrap()
        try? await Task.sleep(for: .milliseconds(50))

        let returned = await coordinator.markIdentityOAuthDisconnected(environment: .live, identityID: "guest.u-g1")
        XCTAssertEqual(returned?.userID, "u-g1")

        for _ in 0..<20 where app.brokerConnectPrompt == nil {
            try? await Task.sleep(for: .milliseconds(15))
        }
        XCTAssertNotNil(app.brokerConnectPrompt)
        XCTAssertNil(app.oauthReconnectPrompt)

        let initialPromptID = app.brokerConnectPrompt?.id
        app.handleServerOAuthReconnectRequired(environment: .live, identityID: nil)
        XCTAssertEqual(app.brokerConnectPrompt?.id, initialPromptID)

        app.dismissBrokerConnectSheet()
        XCTAssertNil(app.brokerConnectPrompt)
        app.handleServerOAuthReconnectRequired(environment: .live, identityID: nil)
        XCTAssertNil(app.brokerConnectPrompt)

        app.lastServerBrokerPromptDismissedAt = nil
        app.isOAuthAuthorizing = true
        app.handleServerOAuthReconnectRequired(environment: .live, identityID: nil)
        XCTAssertNil(app.brokerConnectPrompt)
        app.isOAuthAuthorizing = false

        let payload = """
        {"code":"failed_precondition","message":"connect a brokerage account to use this","details":[{"type":"google.rpc.ErrorInfo","debug":{"reason":"BROKER_OAUTH_REQUIRED","domain":"vicu.trading"}}]}
        """
        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Assistant.getAssistantConfig,
            statusCode: 400,
            json: payload
        )
        struct EmptyPayload: Encodable {}
        do {
            let _: EmptyAPIResponse = try await connect.post(
                path: APIPaths.VicuServer.Assistant.getAssistantConfig,
                body: EmptyPayload(),
                auth: .requiredAppSession
            )
            XCTFail("Expected VicuServerError")
        } catch let error as VicuServerError {
            XCTAssertEqual(error.tradingReason, .brokerOAuthRequired)
        }
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertNotNil(app.brokerConnectPrompt)
        XCTAssertNil(app.oauthReconnectPrompt)
    }

    @MainActor
    func testGuestNavigationGuardsOrdersAndDeepLinks() async throws {
        let app = AppModel(services: .testing())
        app.vicuSession = makeGuestSession()
        app.recomputeActiveAccountContext()
        app.selectedTab = .markets

        app.openOrdersList(symbol: "AAPL", reason: .assetDetail)
        XCTAssertNotNil(app.brokerConnectPrompt)
        XCTAssertNil(app.pendingOrdersListRequest)
        XCTAssertEqual(app.selectedTab, .markets)

        app.brokerConnectPrompt = nil
        app.openOrderDetail(orderID: "ord-1", symbol: "AAPL")
        XCTAssertNotNil(app.brokerConnectPrompt)
        XCTAssertNil(app.pendingOrderDetailRequest)
        XCTAssertEqual(app.selectedTab, .markets)

        app.brokerConnectPrompt = nil
        let deepLink = try XCTUnwrap(VicuDeepLink.order(orderID: "ord-1", symbol: "AAPL", armsCancellation: true))
        XCTAssertTrue(app.handleDeepLink(deepLink))
        XCTAssertNotNil(app.brokerConnectPrompt)
        XCTAssertNil(app.pendingCancellationOrderID)
        XCTAssertEqual(app.selectedTab, .markets)

        app.brokerConnectPrompt = nil
        app.handleNotificationRoute(.orderDetail(orderID: "ord-2", symbol: "MSFT"))
        XCTAssertNotNil(app.brokerConnectPrompt)
        XCTAssertNil(app.pendingOrderDetailRequest)
        XCTAssertEqual(app.selectedTab, .markets)
    }

    func testRateLimitRetryAfterParsingAndLocalizedDisplay() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(RetryAfterParser.parse("42", now: now), 42)
        XCTAssertEqual(RetryAfterParser.parse("0.2", now: now), 1)
        XCTAssertEqual(RetryAfterParser.parse("9999", now: now), 300)
        XCTAssertNil(RetryAfterParser.parse("invalid", now: now))
        XCTAssertNil(RetryAfterParser.parse("0", now: now))

        let future = now.addingTimeInterval(25)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        XCTAssertEqual(RetryAfterParser.parse(formatter.string(from: future), now: now), 25)

        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let sessionStore = InMemoryVicuSessionStore(initialSession: makeGuestSession())
        let transport = PathRoutedConnectTransport()
        let signer = VicuRequestSigner(keyStore: keyStore)
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            baseURL: APIPaths.VicuServer.defaultBaseURL
        )
        let connect = VicuConnectTransport(
            baseURL: APIPaths.VicuServer.defaultBaseURL,
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator
        )

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getQuotes,
            statusCode: 429,
            headers: ["Retry-After": "42"],
            json: #"{"code":"resource_exhausted","message":"too many requests, retry in 42s"}"#
        )
        struct EmptyPayload: Encodable {}
        do {
            let _: EmptyAPIResponse = try await connect.post(
                path: APIPaths.VicuServer.Market.getQuotes,
                body: EmptyPayload(),
                auth: .requiredAppSession
            )
            XCTFail("Expected rate limit VicuServerError")
        } catch let error as VicuServerError {
            XCTAssertTrue(error.isRateLimited)
            XCTAssertEqual(error.retryAfterInterval, 42)
            XCTAssertEqual(
                APIErrorDisplayMessage.message(for: error, locale: Locale(identifier: "en")),
                L10n.API.rateLimited(locale: Locale(identifier: "en"))
            )
        }
    }

    @MainActor
    func testGuestSessionInvalidationSilentlyDeletesOldKeyAndRenewsFreshGuest() async throws {
        let keyStore = InMemoryDeviceKeyStore()
        let sessionStore = InMemoryVicuSessionStore()
        let transport = PathRoutedConnectTransport()
        let signer = VicuRequestSigner(keyStore: keyStore)
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            baseURL: APIPaths.VicuServer.defaultBaseURL
        )
        let connect = VicuConnectTransport(
            baseURL: APIPaths.VicuServer.defaultBaseURL,
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let authClient = VicuAuthClient(connect: connect, keyStore: keyStore, sessionCoordinator: coordinator)
        let services = AppServices.testing(
            vicuAuth: authClient,
            vicuSessionStore: sessionStore,
            deviceKeyStore: keyStore,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let app = AppModel(services: services)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.startGuestSession,
            statusCode: 200,
            json: #"{"tokens":{"accessToken":"at-g1","refreshToken":"rt-g1"},"user":{"id":"u-g1","displayName":"Guest","identities":[{"id":"id-g1","provider":"guest","subject":"sub1","oauthConnected":false}]}}"#
        )
        let started = await app.startGuestSession()
        XCTAssertTrue(started)
        let oldKeyID = try XCTUnwrap(try keyStore.loadSigningKey()?.keyID)
        let oldScopeID = try XCTUnwrap(app.pageCacheScopeID)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.startGuestSession,
            statusCode: 200,
            json: #"{"tokens":{"accessToken":"at-g2","refreshToken":"rt-g2"},"user":{"id":"u-g2","displayName":"Guest","identities":[{"id":"id-g2","provider":"guest","subject":"sub2","oauthConnected":false}]}}"#
        )

        await app.handleServerSessionInvalidated()

        XCTAssertEqual(app.credentialGateState, .unlocked)
        XCTAssertTrue(app.isGuestSession)
        XCTAssertEqual(app.vicuSession?.userID, "u-g2")
        XCTAssertEqual(app.selectedTab, .markets)
        XCTAssertNil(app.credentialMessage)
        let newKeyID = try XCTUnwrap(try keyStore.loadSigningKey()?.keyID)
        XCTAssertNotEqual(newKeyID, oldKeyID)
        let newScopeID = try XCTUnwrap(app.pageCacheScopeID)
        XCTAssertNotEqual(newScopeID, oldScopeID)
        XCTAssertTrue(newScopeID.hasPrefix("guest."))
        let startCount = await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Auth.startGuestSession)
        XCTAssertEqual(startCount, 2)
    }

    @MainActor
    func testGuestSessionInvalidationCooldownAndFailureFallsBackToOnboarding() async throws {
        let keyStore = InMemoryDeviceKeyStore()
        let sessionStore = InMemoryVicuSessionStore()
        let transport = PathRoutedConnectTransport()
        let signer = VicuRequestSigner(keyStore: keyStore)
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            baseURL: APIPaths.VicuServer.defaultBaseURL
        )
        let connect = VicuConnectTransport(
            baseURL: APIPaths.VicuServer.defaultBaseURL,
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let authClient = VicuAuthClient(connect: connect, keyStore: keyStore, sessionCoordinator: coordinator)
        let services = AppServices.testing(
            vicuAuth: authClient,
            vicuSessionStore: sessionStore,
            deviceKeyStore: keyStore,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let app = AppModel(services: services)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.startGuestSession,
            statusCode: 200,
            json: #"{"tokens":{"accessToken":"at-g1","refreshToken":"rt-g1"},"user":{"id":"u-g1","displayName":"Guest","identities":[{"id":"id-g1","provider":"guest","subject":"sub1","oauthConnected":false}]}}"#
        )
        let started = await app.startGuestSession()
        XCTAssertTrue(started)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.startGuestSession,
            statusCode: 200,
            json: #"{"tokens":{"accessToken":"at-g2","refreshToken":"rt-g2"},"user":{"id":"u-g2","displayName":"Guest","identities":[{"id":"id-g2","provider":"guest","subject":"sub2","oauthConnected":false}]}}"#
        )
        await app.handleServerSessionInvalidated()
        XCTAssertTrue(app.isGuestSession)

        await app.handleServerSessionInvalidated()
        XCTAssertEqual(app.credentialGateState, .requiresCredentials)
        XCTAssertFalse(app.isGuestSession)
        XCTAssertNotNil(app.credentialMessage)
        XCTAssertNil(try sessionStore.load())
        XCTAssertNil(try keyStore.loadSigningKey())
        let countAfterCooldown = await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Auth.startGuestSession)
        XCTAssertEqual(countAfterCooldown, 2)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.startGuestSession,
            statusCode: 200,
            json: #"{"tokens":{"accessToken":"at-g3","refreshToken":"rt-g3"},"user":{"id":"u-g3","displayName":"Guest","identities":[{"id":"id-g3","provider":"guest","subject":"sub3","oauthConnected":false}]}}"#
        )
        let restarted = await app.startGuestSession()
        XCTAssertTrue(restarted)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.startGuestSession,
            statusCode: 500,
            json: #"{"code":"internal","message":"server error"}"#
        )
        await app.handleServerSessionInvalidated()
        XCTAssertEqual(app.credentialGateState, .requiresCredentials)
        XCTAssertFalse(app.isGuestSession)
        XCTAssertNotNil(app.credentialMessage)
        XCTAssertNil(try sessionStore.load())
        XCTAssertNil(try keyStore.loadSigningKey())
    }

    @MainActor
    func testVerifyManagedAccountContextAutoSwitchesOnMigratedLongbridgePaperIdentity() async throws {
        let now = Date()
        let keyStore = InMemoryDeviceKeyStore()
        let sessionStore = InMemoryVicuSessionStore()
        let transport = PathRoutedConnectTransport()
        let signer = VicuRequestSigner(keyStore: keyStore)
        try keyStore.generatePendingKey().commit()
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            baseURL: APIPaths.VicuServer.defaultBaseURL
        )
        let connect = VicuConnectTransport(
            baseURL: APIPaths.VicuServer.defaultBaseURL,
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let authClient = VicuAuthClient(connect: connect, keyStore: keyStore, sessionCoordinator: coordinator)
        let tradingClient = VicuTradingClient(connect: connect, sessionCoordinator: coordinator)

        let staleLive = VicuLinkedIdentity(
            id: "id-lb-1",
            provider: "longbridge",
            subject: "LBPT10006416",
            env: "live",
            label: "Longbridge ••6416",
            createdAt: now.addingTimeInterval(-3600),
            lastLoginAt: now,
            oauthConnected: true
        )
        let initialSession = VicuSession(
            accessToken: "at-1",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt-1",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "u-lb",
            displayName: "LB Trader",
            identities: [staleLive]
        )
        try sessionStore.save(initialSession)

        await transport.setResponseSequence(
            forPathSuffix: APIPaths.VicuServer.Trading.getAccount,
            responses: [
                PathRoutedConnectTransport.Response(
                    statusCode: 400,
                    data: Data(#"{"code":"failed_precondition","message":"account is not connected via OAuth","details":[{"type":"google.rpc.ErrorInfo","debug":{"reason":"BROKER_OAUTH_REQUIRED","domain":"vicu.trading","metadata":{"provider":"longbridge","env":"live"}}}]}"#.utf8)
                ),
                PathRoutedConnectTransport.Response(
                    statusCode: 200,
                    data: Data(#"{"account":{"id":"LBPT10006416","accountNumber":"LBPT10006416","status":"ACTIVE","currency":"USD","cash":"100000","buyingPower":"100000","equity":"100000","portfolioValue":"100000"}}"#.utf8)
                ),
            ]
        )
        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.getMe,
            statusCode: 200,
            json: #"{"user":{"id":"u-lb","displayName":"LB Trader","identities":[{"id":"id-lb-1","provider":"longbridge","subject":"LBPT10006416","env":"paper","label":"Longbridge ••6416","oauthConnected":true}]}}"#
        )

        let services = AppServices.testing(
            vicuAuth: authClient,
            vicuTrading: tradingClient,
            vicuSessionStore: sessionStore,
            deviceKeyStore: keyStore,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let app = AppModel(services: services)
        app.environment = TradeEnvironment.live
        app.vicuSession = initialSession
        app.recomputeActiveAccountContext()
        let context = try XCTUnwrap(app.activeAccountContext)

        await app.verifyManagedAccountContext(context, generation: app.credentialOperationGeneration)
        try? await Task.sleep(for: .milliseconds(50))

        XCTAssertEqual(app.environment, TradeEnvironment.paper)
        XCTAssertEqual(app.activeAccountContext?.environment, TradeEnvironment.paper)
        XCTAssertNil(app.oauthReconnectPrompt)
    }
}

private actor CallCounter {
    private(set) var count = 0
    func next() -> Int { count += 1; return count }
}
