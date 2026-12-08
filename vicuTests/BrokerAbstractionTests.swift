import Foundation
import RxSwift
import SwiftUI
import XCTest
@testable import vicu

final class BrokerAbstractionTests: XCTestCase {
    // MARK: - 1. AccountContextResolver Routing & Anti-Cross-Account Rules

    // MARK: - Longbridge accounts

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
        // A sign-in method that is not a brokerage account never becomes an account.
        XCTAssertEqual(session.brokerIdentities(for: .live).map(\.id), ["id-lb", "id-alp-live"])
        XCTAssertEqual(session.alpacaIdentities(for: .live).map(\.id), ["id-alp-live"])

        // The preferred identity decides the active account, whichever broker holds it.
        let chosen = AccountContextResolver.resolve(
            environment: .live, directCredentials: nil, localAlpacaAccountID: nil,
            session: session, preferredIdentityID: "id-lb"
        )
        XCTAssertEqual(
            chosen.context?.route,
            .vicuManaged(provider: .longbridge, identityID: "id-lb", alpacaAccountID: "H10000001")
        )
        XCTAssertEqual(chosen.context?.brokerProvider, .longbridge)
        XCTAssertEqual(chosen.context?.usesVicuMarketData, true)

        let alpacaChosen = AccountContextResolver.resolve(
            environment: .live, directCredentials: nil, localAlpacaAccountID: nil,
            session: session, preferredIdentityID: "id-alp-live"
        )
        XCTAssertEqual(alpacaChosen.context?.brokerProvider, .alpaca)

        // Longbridge has no paper accounts.
        let paper = AccountContextResolver.resolve(
            environment: .paper, directCredentials: nil, localAlpacaAccountID: nil,
            session: session, preferredIdentityID: "id-lb"
        )
        XCTAssertNil(paper.context)

        // Two accounts of different brokers never share cached data.
        XCTAssertNotEqual(chosen.context?.cacheScopeID, alpacaChosen.context?.cacheScopeID)

        // A local Alpaca key is matched against Alpaca identities only: a connected Longbridge
        // account is neither its OAuth counterpart nor a mismatch.
        let key = AlpacaCredentials(keyID: "PKTEST12345678", secretKey: "SKTESTSECRET", environment: .live)
        let withKey = AccountContextResolver.resolve(
            environment: .live, directCredentials: key, localAlpacaAccountID: "alpaca-live-1",
            session: session, preferredIdentityID: "id-lb"
        )
        XCTAssertEqual(withKey.context?.route, .direct(key))
        XCTAssertEqual(withKey.context?.serverOAuthIdentityID, "id-alp-live")
        XCTAssertNil(withKey.mismatchedServerIdentity)
    }

    func testBrokerOAuthTargetAndRequestTarget() {
        XCTAssertEqual(BrokerOAuthTarget.longbridge.environment, .live)
        XCTAssertEqual(BrokerOAuthTarget.longbridge.provider, .longbridge)
        // Longbridge has one environment whatever the app is currently showing.
        XCTAssertEqual(BrokerOAuthTarget(provider: .longbridge, environment: .paper), .longbridge)
        XCTAssertEqual(BrokerOAuthTarget(provider: .alpaca, environment: .paper), .alpaca(.paper))
        XCTAssertEqual(BrokerProvider.longbridge.environments, [.live])

        let target = VicuAccountTargetDTO(provider: .longbridge, environment: .live, identityID: "id-lb")
        XCTAssertEqual(target.provider, "BROKER_PROVIDER_LONGBRIDGE")
        XCTAssertEqual(target.env, "ACCOUNT_ENV_LIVE")
    }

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

        // Verify exact Decimal string preservation and account capability fields in VicuTradingAccountDTO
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

        // Verify AccountDetailFormatter.statusTint treats nil/blank as neutral secondary gray
        XCTAssertEqual(AccountDetailFormatter.statusTint(nil), .secondary)
        XCTAssertEqual(AccountDetailFormatter.statusTint(""), .secondary)
        XCTAssertEqual(AccountDetailFormatter.statusTint("   "), .secondary)
        XCTAssertEqual(AccountDetailFormatter.statusTint("ACTIVE"), AppTheme.ColorToken.positive)
        XCTAssertEqual(AccountDetailFormatter.statusTint(" active "), AppTheme.ColorToken.positive)
        XCTAssertEqual(AccountDetailFormatter.statusTint("INACTIVE"), AppTheme.ColorToken.warning)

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
        let broker = RoutingBrokerGateway(
            alpaca: alpaca,
            vicuTrading: VicuTradingClient(
                connect: VicuConnectTransport(
                    signer: VicuRequestSigner(keyStore: InMemoryDeviceKeyStore()),
                    sessionCoordinator: VicuSessionCoordinator(
                        sessionStore: InMemoryVicuSessionStore(),
                        signer: VicuRequestSigner(keyStore: InMemoryDeviceKeyStore())
                    )
                ),
                sessionCoordinator: VicuSessionCoordinator(
                    sessionStore: InMemoryVicuSessionStore(),
                    signer: VicuRequestSigner(keyStore: InMemoryDeviceKeyStore())
                )
            )
        )
        let markets = MarketsService(
            alpaca: alpaca,
            vicuMarket: StubVicuMarketService(),
            broker: broker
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

        // Verify reconnect-only upgrade sheet & OAuth-only credential loading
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
        XCTAssertEqual(longbridgeIdentity.localizedDisplayLabel(locale: zhHans), "长桥 ••0001")
        XCTAssertEqual(longbridgeIdentity.localizedDisplayLabel(locale: enUS), "Longbridge ••0001")
        XCTAssertEqual(alpacaIdentity.localizedDisplayLabel(locale: zhHans), "Alpaca 模拟账户 ••1234")
        XCTAssertEqual(alpacaIdentity.localizedDisplayLabel(locale: enUS), "Alpaca Paper ••1234")

        // Verify non-US market read-only guards
        XCTAssertTrue("00700.HK".isNonUSMarketSymbol)
        XCTAssertTrue("D05.SG".isNonUSMarketSymbol)
        XCTAssertFalse("BRK.B".isNonUSMarketSymbol)
        let hkPosition = try JSONDecoder().decode(
            AlpacaPosition.self,
            from: Data(#"{"symbol":"00700.HK","exchange":"HK"}"#.utf8)
        )
        XCTAssertFalse(hkPosition.isUSMarketTradable)
        let usPosition = try JSONDecoder().decode(
            AlpacaPosition.self,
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

        // Verify bootstrap / loadAccountState enforces OAuth-only route even if direct Keychain credentials exist
        let directCredStore = InMemoryTestCredentialStore()
        try directCredStore.save(AlpacaCredentials(keyID: "AKLIVE1234", secretKey: "SKLIVE", environment: .live))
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
        let stubOAuth = StubOAuthCoordinator(result: .authorized(code: "c1", state: "state-1"))
        let services = AppServices(
            alpaca: alpaca,
            vicuAuth: stubAuth,
            vicuTrading: RecordingWatchlistTradingSpy(),
            oauthCoordinator: stubOAuth,
            credentialStore: directCredStore,
            configurationStore: configStore,
            pageCache: MemoryPageCacheStore()
        )
        try services.vicuSessionStore.save(stubAuth.returnedSession)
        let app = AppModel(services: services)
        app.environment = .live
        await app.bootstrap()

        XCTAssertNil(app.credentials)
        XCTAssertEqual(app.activeLinkedIdentity?.id, "id-lb")
        XCTAssertEqual(app.activeBrokerDisplayName(locale: zhHans), "长桥")
        XCTAssertEqual(app.activeBrokerAccountLabel(locale: zhHans), "长桥 ••0001")
        XCTAssertEqual(app.activeAccountContext?.modeKind, .vicuManaged)

        app.presentOAuthUpgradeSheet(reason: .reconnectExpired, provider: .longbridge, targetEnvironment: .live)
        let prompt = try XCTUnwrap(app.oauthUpgradePrompt)
        XCTAssertEqual(prompt.reason, .reconnectExpired)
        XCTAssertEqual(prompt.provider, .longbridge)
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
            _ = try await marketClient.fetchMarketOverviewData()
            XCTFail("Expected fetchMarketOverviewData to throw when GetQuotes fails")
        } catch let error as VicuServerError {
            XCTAssertEqual(error.statusCode, 400)
        }

        // 2) Asset market data degrades gracefully when GetQuotes succeeds but GetCandlesticks fails.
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

        // 3) Asset market data throws when both GetQuotes and GetCandlesticks fail.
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

        // 4) An empty-but-successful bars response (pre-open, holiday) is not a failure,
        //    even when GetQuotes fails.
        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getCandlesticks,
            statusCode: 200,
            json: #"{"candlesticks":[]}"#
        )
        let emptyBars = try await marketClient.fetchAssetMarketData(symbol: "SPY", range: .oneDay)
        XCTAssertNil(emptyBars.stockSnapshot)
        XCTAssertTrue(emptyBars.bars.isEmpty)

        // 5) Most-active discovery keeps the curated list when GetQuotes fails.
        let mostActive = try await marketClient.fetchMostActiveMarketSymbols(top: 5, sort: .volume)
        XCTAssertEqual(mostActive.count, 5)
        XCTAssertTrue(mostActive.allSatisfy { $0.price == nil })
    }

    // MARK: - 7. Level-1 Order Book Depth & Hybrid Fallback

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
        // Deliberately unsorted levels + zero-price entry + zero-volume level to test BBO selection.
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

        // 1) includeDepth == false must not poll GetDepth.
        let noDepthBag = DisposeBag()
        let noDepthSub = streamClient.stream(symbol: "SOXL", includeDepth: false)
            .subscribe(onNext: { _ in })
        noDepthSub.disposed(by: noDepthBag)
        try await Task.sleep(nanoseconds: 80_000_000)
        let noDepthCount = await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Market.getDepth)
        XCTAssertEqual(noDepthCount, 0)
        streamClient.reset()

        // 2) includeDepth == true emits initial quote, deduplicates identical quote, and emits on change.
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

    func testMarketsServiceHybridQuoteFallbackAndHistoricalFeedNormalization() async throws {
        let directCreds = AlpacaCredentials(keyID: "PKTEST", secretKey: "SKTEST", environment: .paper)
        let hybridContext = ActiveAccountContext(
            environment: .paper,
            route: .direct(directCreds),
            serverOAuthIdentityID: "id-1",
            displayLabel: "••••TEST",
            prefersVicuMarketData: true
        )

        let directQuote = AlpacaStockQuote(
            symbol: "SOXL",
            askExchange: "Q",
            askPrice: 47.74,
            askSize: 100,
            bidExchange: "Q",
            bidPrice: 47.68,
            bidSize: 200,
            conditions: nil,
            timestamp: "2026-12-03T16:22:00Z",
            tape: nil
        )
        let vicuQuote = AlpacaStockQuote(
            symbol: "SOXL",
            askExchange: nil,
            askPrice: 47.71,
            askSize: 120,
            bidExchange: nil,
            bidPrice: 47.69,
            bidSize: 180,
            conditions: nil,
            timestamp: "2026-12-03T16:22:01Z",
            tape: nil
        )
        let tradeOnlySnapshot = AlpacaStockSnapshot(
            latestTrade: AlpacaStockTrade(
                symbol: "SOXL",
                exchange: nil,
                price: 47.70,
                size: nil,
                timestamp: "2026-12-03T16:22:00Z",
                conditions: nil,
                tape: nil
            ),
            latestQuote: nil,
            minuteBar: nil,
            dailyBar: nil,
            previousDailyBar: nil
        )

        // 1) When VicuMarket lacks latestQuote in Hybrid mode, fallback fills it from Alpaca using .iex feed.
        let soxlAsset = AlpacaAsset(
            id: "SOXL",
            assetClass: "us_equity",
            exchange: "AMEX",
            symbol: "SOXL",
            name: "SOXL",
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
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let (_, _, connect) = try makeVicuMarketTestTransportAndClient(now: now)
        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let coordinator = VicuSessionCoordinator(
            sessionStore: InMemoryVicuSessionStore(),
            signer: VicuRequestSigner(keyStore: keyStore, clock: VicuSigningClock(nowProvider: { now })),
            transport: MockConnectHTTPTransport(),
            baseURL: URL(string: "https://api.vicu.trading")!
        )
        let dummyTrading = VicuTradingClient(connect: connect, sessionCoordinator: coordinator)

        let alpacaStub1 = RecordingAlpacaMarketService(
            snapshotToReturn: AlpacaStockSnapshot(
                latestTrade: nil,
                latestQuote: directQuote,
                minuteBar: nil,
                dailyBar: nil,
                previousDailyBar: nil
            ),
            assetToReturn: soxlAsset
        )
        let vicuStub1 = ConfigurableVicuMarketService(
            assetMarketData: VicuAssetMarketData(
                stockSnapshot: tradeOnlySnapshot,
                bars: [],
                chartBaseline: 42.09,
                latestBar: nil
            ),
            stockSnapshot: tradeOnlySnapshot
        )
        let service1 = MarketsService(
            alpaca: alpacaStub1,
            vicuMarket: vicuStub1,
            broker: RoutingBrokerGateway(alpaca: alpacaStub1, vicuTrading: dummyTrading)
        )

        let filledDetail = try await service1.fetchAssetDetail(
            symbol: "SOXL",
            range: .oneDay,
            feed: .vicuServer,
            context: hybridContext
        )
        XCTAssertEqual(filledDetail.stockSnapshot?.latestTrade?.price, 47.70)
        XCTAssertEqual(filledDetail.stockSnapshot?.latestQuote?.bidPrice, 47.68)
        XCTAssertEqual(filledDetail.stockSnapshot?.latestQuote?.askPrice, 47.74)
        let snapshotFeeds1 = await alpacaStub1.requestedSnapshotFeeds
        XCTAssertEqual(snapshotFeeds1, [.iex])

        // 2) Historical quotes normalize .vicuServer -> .iex before calling Alpaca.
        _ = try await service1.fetchHistoricalStockQuotes(
            symbol: "SOXL",
            feed: .vicuServer,
            start: Date(timeIntervalSince1970: 1_700_000_000),
            end: Date(timeIntervalSince1970: 1_700_000_300),
            limit: 50,
            pageToken: nil,
            sort: .desc,
            context: hybridContext
        )
        let historyFeeds = await alpacaStub1.requestedHistoricalQuoteFeeds
        XCTAssertEqual(historyFeeds, [.iex])

        // 3) When VicuMarket already has a valid quote, Alpaca is NOT called.
        let alpacaStub2 = RecordingAlpacaMarketService(snapshotToReturn: nil, assetToReturn: soxlAsset)
        let vicuWithQuote = ConfigurableVicuMarketService(
            assetMarketData: VicuAssetMarketData(
                stockSnapshot: tradeOnlySnapshot.withLatestQuote(vicuQuote),
                bars: [],
                chartBaseline: 42.09,
                latestBar: nil
            ),
            stockSnapshot: tradeOnlySnapshot.withLatestQuote(vicuQuote)
        )
        let service2 = MarketsService(
            alpaca: alpacaStub2,
            vicuMarket: vicuWithQuote,
            broker: RoutingBrokerGateway(alpaca: alpacaStub2, vicuTrading: dummyTrading)
        )
        let resolved = try await service2.fetchCurrentStockSnapshot(
            symbol: "SOXL",
            feed: .vicuServer,
            context: hybridContext
        )
        XCTAssertEqual(resolved.snapshot?.latestQuote?.bidPrice, 47.69)
        XCTAssertEqual(resolved.snapshot?.latestQuote?.askPrice, 47.71)
        let snapshotFeeds2 = await alpacaStub2.requestedSnapshotFeeds
        XCTAssertTrue(snapshotFeeds2.isEmpty)
    }

    // MARK: - 8. Session Preservation & Split-User Prevention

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

        // 1) Transient Keychain lock error during postRaw must NOT wipe session or key.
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

        // 2) Transient Keychain lock error during refreshSessionSingleFlight must NOT wipe session or key.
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

        // 3) Permanent key loss (invalidStoredKey) MUST clear session & key and throw unauthenticatedSession.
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

    @MainActor
    func testOAuthHandshakeDoesNotSilentlySplitUserAcrossEnvironments() async throws {
        let now = Date()
        let paperIdentity = VicuLinkedIdentity(
            id: "id-paper-1",
            provider: "alpaca",
            subject: "PAPER-UUID",
            env: "paper",
            label: "Alpaca paper ••1111",
            createdAt: now,
            lastLoginAt: now,
            oauthConnected: true
        )
        let initialSession = VicuSession(
            accessToken: "at",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "user-paper",
            displayName: "Paper User",
            identities: [paperIdentity]
        )

        let authStub = RecordingUnauthenticatedLinkAuthService(returnedSession: initialSession)
        let services = AppServices(
            alpaca: RecordingAlpacaMarketService(snapshotToReturn: nil),
            vicuAuth: authStub,
            oauthCoordinator: StubOAuthCoordinator(result: .authorized(code: "c-live", state: "state-1")),
            credentialStore: InMemoryTestCredentialStore(),
            configurationStore: MemoryAppConfigurationStore(),
            pageCache: MemoryPageCacheStore()
        )
        let app = AppModel(services: services)
        app.vicuSession = initialSession
        app.environment = .paper

        // The session is gone and it never held a Live identity. Signing in fresh with Live would
        // create a second user, so the app signs back in with Paper first and links Live to it.
        let result = await app.signInWithAlpacaOAuth(environment: .live)
        guard case .success(.live) = result else {
            return XCTFail("Expected Live to be linked to the restored user, got \(result)")
        }
        let loginEnvironments = await authStub.loginEnvironments
        XCTAssertEqual(loginEnvironments, [.paper])
        let loginCalls = await authStub.loginCallCount
        XCTAssertEqual(loginCalls, 1)
        let startLinkEnvironments = await authStub.startLinkEnvironments
        XCTAssertEqual(startLinkEnvironments, [.live, .live])
        let linkCalls = await authStub.linkCallCount
        XCTAssertEqual(linkCalls, 1)
    }

    // MARK: - 9. Authoritative Alpaca Assets, Parity Fields, & Market Schedule

    func testVicuPositionOrderAssetAndScheduleDTOsAndRPCs() async throws {
        // 1) VicuPositionDTO preserves true, false, and nil (omitted) assetMarginable.
        let posTrue = try JSONDecoder().decode(VicuPositionDTO.self, from: Data(#"{"symbol":"AAPL","assetMarginable":true}"#.utf8)).toAlpacaPosition()
        let posFalse = try JSONDecoder().decode(VicuPositionDTO.self, from: Data(#"{"symbol":"GME","assetMarginable":false}"#.utf8)).toAlpacaPosition()
        let posNil = try JSONDecoder().decode(VicuPositionDTO.self, from: Data(#"{"symbol":"NVDA"}"#.utf8)).toAlpacaPosition()
        XCTAssertEqual(posTrue.assetMarginable, true)
        XCTAssertEqual(posFalse.assetMarginable, false)
        XCTAssertNil(posNil.assetMarginable)

        // 2) VicuOrderDTO decodes bracket orderClass, recursive legs, timestamps, and hwm, defaulting omitted orderClass to "simple".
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

        // 3) VicuTradingClient.getAsset & getMarketSchedule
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

        // Omitted bools (shortable, easyToBorrow, marginable) decode as false (proto3 wire semantics).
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

        // 1) VicuMarketClient curated assets list must never fabricate trading permissions.
        let curatedAssets = try await marketClient.fetchAssets(assetClass: "us_equity")
        XCTAssertFalse(curatedAssets.isEmpty)
        XCTAssertTrue(curatedAssets.allSatisfy {
            $0.tradable == nil && $0.marginable == nil && $0.shortable == nil && $0.fractionable == nil && $0.attributes == nil
        })

        // 2) MarketsService in Managed mode uses authoritative Alpaca asset and real market schedule.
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
        let managedGateway = RoutingBrokerGateway(
            alpaca: RecordingAlpacaMarketService(snapshotToReturn: nil),
            vicuTrading: tradingClient
        )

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
            alpaca: RecordingAlpacaMarketService(snapshotToReturn: nil),
            vicuMarket: vicuMarketStub,
            broker: managedGateway
        )
        let managedContext = ActiveAccountContext(
            environment: .paper,
            route: .vicuManaged(provider: .alpaca, identityID: "id-paper-1", alpacaAccountID: "acct-1"),
            serverOAuthIdentityID: "id-paper-1",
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

        // When GetMarketSchedule fails, fetchMarketOverview and fetchAssetDetail must throw (no silent fake fallback).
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

        // 3) MarketsService in Hybrid mode also uses Direct Alpaca asset and schedule.
        let hybridAsset = AlpacaAsset(
            id: "alpaca-gme-id",
            assetClass: "us_equity",
            exchange: "NYSE",
            symbol: "GME",
            name: "GameStop Corp.",
            status: "active",
            tradable: true,
            marginable: false,
            maintenanceMarginRequirement: 100,
            marginRequirementLong: nil,
            marginRequirementShort: nil,
            shortable: false,
            easyToBorrow: false,
            borrowStatus: nil,
            fractionable: false,
            attributes: ["overnight_tradable"]
        )
        let hybridAlpaca = RecordingAlpacaMarketService(snapshotToReturn: nil, assetToReturn: hybridAsset)
        let hybridGateway = RoutingBrokerGateway(alpaca: hybridAlpaca, vicuTrading: tradingClient)
        let hybridMarkets = MarketsService(
            alpaca: hybridAlpaca,
            vicuMarket: vicuMarketStub,
            broker: hybridGateway
        )
        let hybridContext = ActiveAccountContext(
            environment: .paper,
            route: .direct(AlpacaCredentials(keyID: "PKTEST1234", secretKey: "SKTEST", environment: .paper)),
            serverOAuthIdentityID: nil,
            displayLabel: "Direct",
            prefersVicuMarketData: true
        )
        let hybridDetail = try await hybridMarkets.fetchAssetDetail(
            symbol: "GME",
            range: .oneDay,
            feed: .vicuServer,
            context: hybridContext
        )
        XCTAssertEqual(hybridDetail.asset.id, "alpaca-gme-id")
        XCTAssertEqual(hybridDetail.asset.marginable, false)
        XCTAssertEqual(hybridDetail.asset.shortable, false)
        XCTAssertEqual(hybridDetail.asset.fractionable, false)
        XCTAssertEqual(hybridDetail.asset.attributes, ["overnight_tradable"])

        // 4) OptionTradeStore enforces optionsTradingLevel uniformly (blocks nil and 0; no server-defer bypass).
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

    // MARK: - 10. Longbridge OAuth, Reconnect Routing, Link Guard, & Capabilities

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
        let start = try await client.startBrokerOAuth(provider: .longbridge)
        XCTAssertEqual(start.state, "lb-s1")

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

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.startLinkBrokerOAuth,
            statusCode: 200,
            json: #"{"authorizeUrl":"https://openapi.longbridge.com/oauth2/authorize?state=lb-s2","state":"lb-s2"}"#
        )
        let linkStart = try await client.startLinkBrokerOAuth(provider: .longbridge)
        XCTAssertEqual(linkStart.state, "lb-s2")

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.linkBrokerOAuth,
            statusCode: 200,
            json: #"{"user":\#(userJSON)}"#
        )
        let linked = try await client.linkBrokerOAuth(provider: .longbridge, code: "code-2", state: "lb-s2")
        XCTAssertEqual(linked.userID, "u-lb")
        let loginCount = await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Auth.loginWithBrokerOAuth)
        let linkCount = await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Auth.linkBrokerOAuth)
        XCTAssertEqual(loginCount, 1)
        XCTAssertEqual(linkCount, 1)
    }

    func testLongbridgeCapabilitiesDisableHistoryAndWatchlistsShortCircuitLocally() async throws {
        XCTAssertTrue(BrokerCapabilities.directAlpaca.supportsPortfolioHistory)
        XCTAssertTrue(BrokerCapabilities.vicuManaged.supportsPortfolioHistory)
        XCTAssertFalse(BrokerCapabilities.vicuManagedLongbridge.supportsPortfolioHistory)
        XCTAssertFalse(BrokerCapabilities.vicuManagedLongbridge.supportsRemoteWatchlists)

        let tradingSpy = RecordingWatchlistTradingSpy()
        let configStore = MemoryAppConfigurationStore()
        let service = WatchlistsService(
            alpaca: RecordingAlpacaMarketService(snapshotToReturn: nil),
            markets: DummyWatchlistMarketsService(),
            vicuTrading: tradingSpy,
            configurationStore: configStore
        )
        let lbContext = ActiveAccountContext(
            environment: .live,
            route: .vicuManaged(provider: .longbridge, identityID: "id-lb-1", alpacaAccountID: "H10000001"),
            serverOAuthIdentityID: "id-lb-1",
            displayLabel: "Longbridge ••0001"
        )
        _ = try await service.createWatchlist(name: "Core", symbols: ["AAPL"], context: lbContext)
        let lists = try await service.fetchWatchlists(context: lbContext)
        XCTAssertEqual(lists.count, 1)
        XCTAssertEqual(lists.first?.name, "Core")
        let remoteCalls = await tradingSpy.callCount
        XCTAssertEqual(remoteCalls, 0, "Longbridge watchlists must short-circuit locally without remote RPCs")
    }

    @MainActor
    func testLongbridgeReconnectPropagatesProviderAndLinkIntentRefusesOrphanSignIn() async throws {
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
        let authSpy = RecordingBrokerAuthSpy(returnedSession: initialSession)
        let services = AppServices(
            alpaca: RecordingAlpacaMarketService(snapshotToReturn: nil),
            vicuAuth: authSpy,
            oauthCoordinator: StubOAuthCoordinator(result: .authorized(code: "lb-code", state: "state-1")),
            credentialStore: InMemoryTestCredentialStore(),
            configurationStore: MemoryAppConfigurationStore(),
            pageCache: MemoryPageCacheStore()
        )
        let app = AppModel(services: services)
        app.environment = .live
        try services.vicuSessionStore.save(initialSession)
        app.vicuSession = initialSession
        app.recomputeActiveAccountContext()

        app.handleServerOAuthReconnectRequired(environment: .live, identityID: "id-lb-1")
        XCTAssertEqual(app.oauthUpgradePrompt?.provider, .longbridge)

        guard let prompt = app.oauthUpgradePrompt else {
            return XCTFail("Expected OAuth upgrade prompt")
        }
        let reconnectResult = await app.authorizeOAuthForUpgradePrompt(prompt)
        guard case .success(.live) = reconnectResult else {
            return XCTFail("Expected Longbridge reconnect success, got \(reconnectResult)")
        }
        let startBrokers = await authSpy.startedBrokers
        XCTAssertEqual(startBrokers, [.longbridge])
        let alpacaLogins = await authSpy.alpacaLoginCalls
        XCTAssertEqual(alpacaLogins, 0, "Longbridge reconnect must never call Alpaca OAuth")

        // When unauthenticated with no session on `.link`, linkBrokerOAuthIdentity must refuse to
        // fall back to standalone login (which would create a second orphan user).
        app.vicuSession = nil
        app.recomputeActiveAccountContext()
        let linkResult = await app.linkBrokerOAuthIdentity(.longbridge)
        guard case .failure = linkResult else {
            return XCTFail("Expected unauthenticated link attempt to fail rather than creating an orphan account")
        }
        let loginsAfterUnauthLink = await authSpy.startedBrokers.count
        XCTAssertEqual(loginsAfterUnauthLink, 1)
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
    }

    private var routes: [String: Response] = [:]
    private var sequences: [String: [Response]] = [:]
    private var requestedURLs: [URL] = []

    func setResponse(forPathSuffix suffix: String, statusCode: Int, json: String) {
        routes[suffix] = Response(statusCode: statusCode, data: Data(json.utf8))
    }

    func setResponseSequence(forPathSuffix suffix: String, responses: [Response]) {
        sequences[suffix] = responses
    }

    func requestCount(forPathSuffix suffix: String) -> Int {
        requestedURLs.filter { $0.path.hasSuffix(suffix) }.count
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let url = request.url ?? URL(string: "https://api.vicu.trading")!
        requestedURLs.append(url)
        let matched: Response
        if let seqKey = sequences.keys.first(where: { url.path.hasSuffix($0) }),
           var queue = sequences[seqKey], !queue.isEmpty {
            matched = queue.count > 1 ? queue.removeFirst() : queue[0]
            sequences[seqKey] = queue
        } else {
            matched = routes.first { url.path.hasSuffix($0.key) }?.value
                ?? Response(statusCode: 200, data: Data("{}".utf8))
        }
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
    func startBrokerOAuth(provider: BrokerProvider) async throws -> AlpacaOAuthStartChallenge {
        AlpacaOAuthStartChallenge(
            authorizeURL: URL(string: "https://openapi.longbridge.com/oauth2/authorize?state=state-1")!,
            state: "state-1"
        )
    }
    func loginWithBrokerOAuth(provider: BrokerProvider, code: String, state: String, deviceName: String) async throws -> VicuSession {
        returnedSession
    }
    func startLinkBrokerOAuth(provider: BrokerProvider) async throws -> AlpacaOAuthStartChallenge {
        AlpacaOAuthStartChallenge(
            authorizeURL: URL(string: "https://openapi.longbridge.com/oauth2/authorize?state=state-1")!,
            state: "state-1"
        )
    }
    func linkBrokerOAuth(provider: BrokerProvider, code: String, state: String) async throws -> VicuSession {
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

private actor RecordingAlpacaMarketService: AlpacaServicing {
    let snapshotToReturn: AlpacaStockSnapshot?
    let assetToReturn: AlpacaAsset?
    private(set) var requestedSnapshotFeeds: [AlpacaMarketDataFeed] = []
    private(set) var requestedHistoricalQuoteFeeds: [AlpacaMarketDataFeed] = []

    init(snapshotToReturn: AlpacaStockSnapshot?, assetToReturn: AlpacaAsset? = nil) {
        self.snapshotToReturn = snapshotToReturn
        self.assetToReturn = assetToReturn
    }

    func testConnection(credentials: AlpacaCredentials) async throws {}
    func fetchAccount(credentials: AlpacaCredentials) async throws -> AlpacaAccount { throw APIClientError.emptyResponse }
    func fetchAccountActivities(pageSize: Int, pageToken: String?, credentials: AlpacaCredentials) async throws -> AlpacaAccountActivitiesPage {
        throw APIClientError.emptyResponse
    }
    func fetchPositions(credentials: AlpacaCredentials) async throws -> [AlpacaPosition] { [] }
    func fetchOpenPosition(symbolOrAssetID: String, credentials: AlpacaCredentials) async throws -> AlpacaPosition? { nil }
    func closeOpenPosition(symbolOrAssetID: String, credentials: AlpacaCredentials) async throws -> AlpacaOrder { throw APIClientError.emptyResponse }
    func fetchRecentOrders(credentials: AlpacaCredentials) async throws -> [AlpacaOrder] { [] }
    func fetchSymbolOrders(symbol: String, after: Date?, limit: Int, credentials: AlpacaCredentials) async throws -> [AlpacaOrder] { [] }
    func fetchOrder(id: String, nested: Bool, credentials: AlpacaCredentials) async throws -> AlpacaOrder { throw APIClientError.emptyResponse }
    func cancelOrder(id: String, credentials: AlpacaCredentials) async throws {}
    func replaceOrder(id: String, request: AlpacaReplaceOrderRequest, credentials: AlpacaCredentials) async throws -> AlpacaOrder { throw APIClientError.emptyResponse }
    func fetchMarketOverview(credentials: AlpacaCredentials) async throws -> MarketOverview { throw APIClientError.emptyResponse }
    func fetchMarketSchedule(startDate: String?, endDate: String?, credentials: AlpacaCredentials) async throws -> BrokerMarketSchedule {
        BrokerMarketSchedule(
            clock: AlpacaMarketClock(
                timestamp: "2026-12-03T16:22:00Z",
                isMarketDay: true,
                isOpen: true,
                nextOpen: nil,
                nextClose: nil,
                phase: "open",
                phaseUntil: nil
            ),
            calendar: [],
            overnightCalendar: []
        )
    }
    func fetchMarketIndexQuotes(feed: AlpacaMarketDataFeed, credentials: AlpacaCredentials) async throws -> [MarketIndexQuote] { [] }
    func fetchMarketCalendar(market: String, start: String, end: String, credentials: AlpacaCredentials) async throws -> [AlpacaCalendarDay] { [] }
    func fetchAssets(assetClass: String?, credentials: AlpacaCredentials) async throws -> [AlpacaAsset] { [] }
    func fetchAsset(symbolOrAssetID: String, credentials: AlpacaCredentials) async throws -> AlpacaAsset {
        if let assetToReturn {
            return assetToReturn
        }
        throw APIClientError.emptyResponse
    }
    func fetchAssetDetail(symbol: String, range: AssetChartRange, feed: AlpacaMarketDataFeed, credentials: AlpacaCredentials) async throws -> AssetDetailSnapshot {
        throw APIClientError.emptyResponse
    }
    func fetchStockSnapshot(symbol: String, feed: AlpacaMarketDataFeed, credentials: AlpacaCredentials) async throws -> AlpacaStockSnapshot? {
        requestedSnapshotFeeds.append(feed)
        return snapshotToReturn
    }
    func fetchCurrentStockSnapshot(symbol: String, feed: AlpacaMarketDataFeed, credentials: AlpacaCredentials) async throws -> AlpacaResolvedStockSnapshot {
        throw APIClientError.emptyResponse
    }
    func fetchLatestStockBar(symbol: String, feed: AlpacaMarketDataFeed, credentials: AlpacaCredentials) async throws -> AlpacaMarketBar? { nil }
    func fetchHistoricalStockQuotes(symbol: String, feed: AlpacaMarketDataFeed, start: Date, end: Date, limit: Int, pageToken: String?, sort: AlpacaSortDirection, credentials: AlpacaCredentials) async throws -> AlpacaStockQuotesPage {
        requestedHistoricalQuoteFeeds.append(feed)
        return AlpacaStockQuotesPage(quotes: [], nextPageToken: nil)
    }
    func fetchOptionChain(symbol: String, feed: AlpacaOptionFeed, type: AlpacaOptionContractType?, expirationDate: String?, limit: Int, pageToken: String?, credentials: AlpacaCredentials) async throws -> AlpacaOptionChainPage {
        AlpacaOptionChainPage(snapshots: [], nextPageToken: nil)
    }
    func fetchOptionSnapshots(symbols: [String], feed: AlpacaOptionFeed, limit: Int, pageToken: String?, credentials: AlpacaCredentials) async throws -> AlpacaOptionSnapshotsPage {
        AlpacaOptionSnapshotsPage(snapshots: [], nextPageToken: nil)
    }
    func fetchOptionBars(symbol: String, range: AssetChartRange, feed: AlpacaOptionFeed, limit: Int, pageToken: String?, sort: AlpacaSortDirection, credentials: AlpacaCredentials) async throws -> AlpacaOptionBarsPage {
        throw APIClientError.emptyResponse
    }
    func fetchOptionTrades(symbol: String, range: AssetChartRange, feed: AlpacaOptionFeed, limit: Int, pageToken: String?, sort: AlpacaSortDirection, credentials: AlpacaCredentials) async throws -> AlpacaOptionTradesPage {
        throw APIClientError.emptyResponse
    }
    func fetchLatestOptionTrades(symbols: [String], feed: AlpacaOptionFeed, credentials: AlpacaCredentials) async throws -> [String: AlpacaOptionTrade] { [:] }
    func fetchOptionContracts(symbol: String, expirationDateGTE: String?, expirationDateLTE: String?, limit: Int, pageToken: String?, credentials: AlpacaCredentials) async throws -> AlpacaOptionContractsPage {
        AlpacaOptionContractsPage(contracts: [], nextPageToken: nil)
    }
    func fetchNews(symbols: [String], start: Date?, end: Date?, limit: Int, pageToken: String?, credentials: AlpacaCredentials) async throws -> AlpacaNewsPage {
        AlpacaNewsPage(articles: [], nextPageToken: nil)
    }
    func fetchStockBars(symbol: String, range: AssetChartRange, feed: AlpacaMarketDataFeed, credentials: AlpacaCredentials) async throws -> [AlpacaMarketBar] { [] }
    func fetchMarketSymbols(symbols: [String], credentials: AlpacaCredentials) async throws -> [MarketActiveSymbol] { [] }
    func fetchMostActiveMarketSymbols(top: Int, sort: MarketMostActiveSort, credentials: AlpacaCredentials) async throws -> [MarketActiveSymbol] { [] }
    func fetchWatchlists(credentials: AlpacaCredentials) async throws -> [AlpacaWatchlist] { [] }
    func fetchWatchlist(id: String, credentials: AlpacaCredentials) async throws -> AlpacaWatchlist { throw APIClientError.emptyResponse }
    func createWatchlist(name: String, symbols: [String], credentials: AlpacaCredentials) async throws -> AlpacaWatchlist { throw APIClientError.emptyResponse }
    func updateWatchlist(id: String, name: String, symbols: [String], credentials: AlpacaCredentials) async throws -> AlpacaWatchlist { throw APIClientError.emptyResponse }
    func deleteWatchlist(id: String, credentials: AlpacaCredentials) async throws {}
    func addSymbol(_ symbol: String, toWatchlist id: String, credentials: AlpacaCredentials) async throws -> AlpacaWatchlist { throw APIClientError.emptyResponse }
    func removeSymbol(_ symbol: String, fromWatchlist id: String, credentials: AlpacaCredentials) async throws -> AlpacaWatchlist { throw APIClientError.emptyResponse }
    func fetchPortfolioHistory(range: PortfolioHistoryRange, accountCreatedAt: String?, credentials: AlpacaCredentials) async throws -> [PortfolioHistoryPoint] { [] }
    func submitOrder(_ draft: OrderDraft, clientOrderID: String?, credentials: AlpacaCredentials) async throws -> AlpacaOrder { throw APIClientError.emptyResponse }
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

/// Rejects the first link attempt as unauthenticated (the session is gone), then accepts.
private actor RecordingUnauthenticatedLinkAuthService: VicuAuthServicing {
    let returnedSession: VicuSession
    private(set) var startLinkEnvironments: [TradeEnvironment] = []
    private(set) var loginEnvironments: [TradeEnvironment] = []
    private(set) var loginCallCount = 0
    private(set) var linkCallCount = 0

    init(returnedSession: VicuSession) {
        self.returnedSession = returnedSession
    }

    private var challenge: AlpacaOAuthStartChallenge {
        AlpacaOAuthStartChallenge(
            authorizeURL: URL(string: "https://app.alpaca.markets/oauth/authorize?state=state-1")!,
            state: "state-1"
        )
    }

    func startAlpacaOAuth(environment: TradeEnvironment) async throws -> AlpacaOAuthStartChallenge {
        loginEnvironments.append(environment)
        return challenge
    }

    func loginWithAlpacaOAuth(code: String, state: String, deviceName: String) async throws -> VicuSession {
        loginCallCount += 1
        return returnedSession
    }

    func startLinkAlpacaOAuth(environment: TradeEnvironment) async throws -> AlpacaOAuthStartChallenge {
        startLinkEnvironments.append(environment)
        if startLinkEnvironments.count == 1 {
            throw VicuServerError.unauthenticatedSession
        }
        return challenge
    }

    func linkAlpacaOAuth(code: String, state: String) async throws -> VicuSession {
        linkCallCount += 1
        return returnedSession
    }

    func startBrokerOAuth(provider: BrokerProvider) async throws -> AlpacaOAuthStartChallenge { challenge }

    func loginWithBrokerOAuth(provider: BrokerProvider, code: String, state: String, deviceName: String) async throws -> VicuSession {
        loginCallCount += 1
        return returnedSession
    }

    func startLinkBrokerOAuth(provider: BrokerProvider) async throws -> AlpacaOAuthStartChallenge { challenge }

    func linkBrokerOAuth(provider: BrokerProvider, code: String, state: String) async throws -> VicuSession {
        linkCallCount += 1
        return returnedSession
    }

    func fetchCurrentUser() async throws -> VicuSession { returnedSession }
    func unlinkIdentity(identityID: String) async throws -> VicuSession { returnedSession }
    func deleteAccount() async throws {}
    func logout() async {}
}

private actor RecordingWatchlistTradingSpy: VicuTradingServicing {
    private(set) var callCount = 0

    func getAccount(target: VicuAccountTargetDTO) async throws -> AlpacaAccount { callCount += 1; throw APIClientError.emptyResponse }
    func getPortfolioHistory(target: VicuAccountTargetDTO, range: PortfolioHistoryRange, accountCreatedAt: String?) async throws -> [PortfolioHistoryPoint] { callCount += 1; return [] }
    func listPositions(target: VicuAccountTargetDTO) async throws -> [AlpacaPosition] { callCount += 1; return [] }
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
    func fetchHistoricalStockQuotes(symbol: String, feed: AlpacaMarketDataFeed, start: Date, end: Date, limit: Int, pageToken: String?, sort: AlpacaSortDirection, context: ActiveAccountContext) async throws -> AlpacaStockQuotesPage { AlpacaStockQuotesPage(quotes: [], nextPageToken: nil) }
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

    func startAlpacaOAuth(environment: TradeEnvironment) async throws -> AlpacaOAuthStartChallenge {
        alpacaLoginCalls += 1
        return challenge
    }

    func loginWithAlpacaOAuth(code: String, state: String, deviceName: String) async throws -> VicuSession {
        alpacaLoginCalls += 1
        return returnedSession
    }

    func startLinkAlpacaOAuth(environment: TradeEnvironment) async throws -> AlpacaOAuthStartChallenge {
        alpacaLoginCalls += 1
        return challenge
    }

    func linkAlpacaOAuth(code: String, state: String) async throws -> VicuSession {
        alpacaLoginCalls += 1
        return returnedSession
    }

    func startBrokerOAuth(provider: BrokerProvider) async throws -> AlpacaOAuthStartChallenge {
        startedBrokers.append(provider)
        return challenge
    }

    func loginWithBrokerOAuth(provider: BrokerProvider, code: String, state: String, deviceName: String) async throws -> VicuSession {
        returnedSession
    }

    func startLinkBrokerOAuth(provider: BrokerProvider) async throws -> AlpacaOAuthStartChallenge {
        throw VicuServerError.unauthenticatedSession
    }

    func linkBrokerOAuth(provider: BrokerProvider, code: String, state: String) async throws -> VicuSession {
        returnedSession
    }

    func fetchCurrentUser() async throws -> VicuSession { returnedSession }
    func unlinkIdentity(identityID: String) async throws -> VicuSession { returnedSession }
    func deleteAccount() async throws {}
    func logout() async {}
}
