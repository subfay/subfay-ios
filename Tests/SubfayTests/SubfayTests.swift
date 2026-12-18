import XCTest
@testable import Subfay

final class SubfayTests: XCTestCase {
    var server: FakeServer!
    var store: FakeStore!
    var storage: MemoryStorage!

    override func setUp() {
        super.setUp()
        server = FakeServer()
        store = FakeStore()
        storage = MemoryStorage()
    }

    private func configure(environment: Subfay.Environment = .production, key: String = TestKeys.live, store: StoreBridge? = nil) throws {
        try Subfay.configure(
            apiKey: key,
            environment: environment,
            options: ConfigOptions(logLevel: .none, storage: storage),
            store: store ?? self.store,
            transport: server)
    }

    // MARK: Keys

    func testRefusesSecretKey() {
        XCTAssertThrowsError(try configure(key: "sk_live_abc")) { error in
            guard case SubfayError.invalidConfiguration = error else { return XCTFail("\(error)") }
        }
    }

    func testRefusesKeyForOtherEnvironment() {
        XCTAssertThrowsError(try configure(environment: .production, key: TestKeys.sandbox))
        XCTAssertThrowsError(try configure(environment: .sandbox, key: TestKeys.live))
        XCTAssertNoThrow(try configure(environment: .sandbox, key: TestKeys.sandbox))
    }

    // MARK: Identify and entitlements

    func testIdentifyUsesServerAndCustomerRoute() async throws {
        server.standard(entitlements: [["key": "pro", "isActive": true, "expiresAt": "2099-01-01T00:00:00.0000000Z"]])
        try configure()

        let customer = try await Subfay.identify(appUserId: "user-42")
        XCTAssertEqual(customer.externalId, "user-42")
        XCTAssertEqual(customer.id, "6f1c1e1a-1111-4b8e-9a51-0e6c3bfa0001")

        let identify = try XCTUnwrap(server.calls("POST", "/customers/identify").first)
        XCTAssertEqual(identify.headers["X-API-Key"], TestKeys.live)
        let deviceId = try XCTUnwrap(identify.headers["X-Device-Id"])
        XCTAssertFalse(deviceId.isEmpty)
        XCTAssertEqual(identify.body?["externalId"] as? String, "user-42")
        XCTAssertEqual(identify.body?["deviceId"] as? String, deviceId)
        XCTAssertNil(identify.headers["Authorization"])

        let entitlements = try XCTUnwrap(server.calls("GET", "/customers/me/entitlements").first)
        XCTAssertEqual(entitlements.headers["Authorization"], "Bearer token-user-42")
        XCTAssertEqual(entitlements.headers["X-Device-Id"], deviceId)

        let keys = try await Subfay.getEntitlements()
        XCTAssertEqual(keys, ["pro"])
        let hasPro = try await Subfay.hasEntitlement("pro")
        XCTAssertTrue(hasPro)
        // 1.0 called /entitlements/{id}; nothing may call it now.
        XCTAssertTrue(server.requests.allSatisfy { !$0.path.hasPrefix("/entitlements") })
    }

    func testInactiveAndDuplicateEntitlements() async throws {
        server.standard(entitlements: [
            ["key": "pro", "isActive": true, "expiresAt": "2030-01-01T00:00:00Z"],
            ["key": "pro", "isActive": true, "expiresAt": "2031-01-01T00:00:00Z"],
            ["key": "old", "isActive": false, "expiresAt": "2020-01-01T00:00:00Z"],
            ["key": "lifetime", "isActive": true]
        ])
        try configure()
        try await Subfay.identify(appUserId: "u1")

        let details = try await Subfay.getEntitlementDetails()
        XCTAssertEqual(details.map(\.key), ["pro", "lifetime"])
        XCTAssertEqual(details[0].expiresAt, SubfayDate.parse("2031-01-01T00:00:00Z"))
        XCTAssertNil(details[1].expiresAt)
    }

    func testExpiredTokenIdentifiesAgainAndRetries() async throws {
        server.standard()
        var entitlementCalls = 0
        server.on("GET", "/customers/me/entitlements") { _ in
            entitlementCalls += 1
            if entitlementCalls == 2 { return (401, ["success": false, "error": "expired"], [:]) }
            return (200, ["success": true, "data": [["key": "pro", "isActive": true]]], [:])
        }
        try configure()
        try await Subfay.identify(appUserId: "u1")
        let keys = try await Subfay.syncEntitlements()

        XCTAssertEqual(keys, ["pro"])
        XCTAssertEqual(server.calls("POST", "/customers/identify").count, 2)
        XCTAssertEqual(entitlementCalls, 3)
    }

    func testOfflineKeepsCachedEntitlements() async throws {
        server.standard(entitlements: [["key": "pro", "isActive": true]])
        try configure()
        try await Subfay.identify(appUserId: "u1")

        server.offline = true
        let keys = try await Subfay.syncEntitlements()
        XCTAssertEqual(keys, ["pro"])
        XCTAssertTrue(Subfay.isStale)
    }

    func testSessionSurvivesRestart() async throws {
        server.standard(entitlements: [["key": "pro", "isActive": true]])
        try configure()
        try await Subfay.identify(appUserId: "u1")
        let deviceId = server.requests[0].headers["X-Device-Id"]

        // A new launch with the same storage, offline.
        server.offline = true
        try configure()
        XCTAssertEqual(Subfay.getCurrentCustomer()?.externalId, "u1")
        XCTAssertTrue(Subfay.isStale)
        let keys = try await Subfay.getEntitlements()
        XCTAssertEqual(keys, ["pro"])

        server.offline = false
        try await Subfay.syncEntitlements()
        XCTAssertEqual(server.requests.last?.headers["X-Device-Id"], deviceId)
        XCTAssertEqual(server.requests.last?.headers["Authorization"], "Bearer token-u1")
    }

    func testSwitchingUserDropsOldEntitlements() async throws {
        server.standard()
        server.on("GET", "/customers/me/entitlements") { request in
            let pro = request.headers["Authorization"] == "Bearer token-a"
            return (200, ["success": true, "data": pro ? [["key": "pro", "isActive": true]] : []], [:])
        }
        try configure()
        try await Subfay.identify(appUserId: "a")
        let first = try await Subfay.getEntitlements()
        XCTAssertEqual(first, ["pro"])
        try await Subfay.identify(appUserId: "b")
        let second = try await Subfay.getEntitlements()
        XCTAssertEqual(second, [])
    }

    func testLogoutClearsSession() async throws {
        server.standard(entitlements: [["key": "pro", "isActive": true]])
        try configure()
        try await Subfay.identify(appUserId: "u1")
        Subfay.logout()
        XCTAssertNil(Subfay.getCurrentCustomer())
        let keys = try await Subfay.getEntitlements()
        XCTAssertEqual(keys, [])
        XCTAssertNil(storage.string(forKey: "subfay_session_v2"))
    }

    func testCallsBeforeConfigureOrIdentify() async throws {
        try configure()
        do {
            _ = try await Subfay.syncEntitlements()
            XCTFail("expected notIdentified")
        } catch SubfayError.notIdentified {}
        do {
            _ = try await Subfay.purchase(productId: "pro_monthly")
            XCTFail("expected notIdentified")
        } catch SubfayError.notIdentified {}
    }

    // MARK: Purchases

    func testPurchaseValidatesOnServerThenFinishes() async throws {
        server.standard()
        server.on("POST", "/iap/validate") { _ in
            (200, ["success": true, "data": ["isValid": true, "activeEntitlements": [["key": "pro", "isActive": true]]]], [:])
        }
        var grant = false
        server.on("GET", "/customers/me/entitlements") { _ in
            (200, ["success": true, "data": grant ? [["key": "pro", "isActive": true]] : []], [:])
        }
        store.outcome = .success(StoreTransaction(id: "2000000123", originalId: "2000000100", productId: "pro_monthly"))
        try configure()
        try await Subfay.identify(appUserId: "user-42")

        grant = true
        let result = try await Subfay.purchase(productId: "pro_monthly")
        guard case .purchased(let verdict) = result else { return XCTFail("\(result)") }
        XCTAssertTrue(verdict.isValid)

        let validate = try XCTUnwrap(server.calls("POST", "/iap/validate").first)
        XCTAssertEqual(validate.body?["platform"] as? String, "ios")
        XCTAssertEqual(validate.body?["transactionId"] as? String, "2000000123")
        XCTAssertEqual(validate.body?["appUserId"] as? String, "user-42")
        XCTAssertNil(validate.body?["receiptData"])
        XCTAssertEqual(store.finished, ["2000000123"])
        let keys = try await Subfay.getEntitlements()
        XCTAssertEqual(keys, ["pro"])
    }

    func testRejectedPurchaseStaysUnfinished() async throws {
        server.standard()
        server.on("POST", "/iap/validate", data: ["isValid": false, "errorMessage": "Transaction not found"])
        store.outcome = .success(StoreTransaction(id: "1", originalId: "1", productId: "pro_monthly"))
        try configure()
        try await Subfay.identify(appUserId: "u1")

        let result = try await Subfay.purchase(productId: "pro_monthly")
        guard case .rejected(let verdict) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(verdict.errorMessage, "Transaction not found")
        XCTAssertTrue(store.finished.isEmpty)
    }

    func testServerDownLeavesTransactionOpen() async throws {
        server.standard()
        server.on("POST", "/iap/validate") { _ in (503, ["success": false, "error": "down"], [:]) }
        store.outcome = .success(StoreTransaction(id: "1", originalId: "1", productId: "pro_monthly"))
        try configure()
        try await Subfay.identify(appUserId: "u1")

        do {
            _ = try await Subfay.purchase(productId: "pro_monthly")
            XCTFail("expected serverError")
        } catch SubfayError.serverError(let status, _) {
            XCTAssertEqual(status, 503)
        }
        XCTAssertTrue(store.finished.isEmpty)
    }

    func testCancelledAndPendingDoNotValidate() async throws {
        server.standard()
        try configure()
        try await Subfay.identify(appUserId: "u1")

        store.outcome = .cancelled
        let cancelled = try await Subfay.purchase(productId: "p")
        XCTAssertEqual(cancelled, .cancelled)
        store.outcome = .pending
        let pending = try await Subfay.purchase(productId: "p")
        XCTAssertEqual(pending, .pending)
        XCTAssertTrue(server.calls("POST", "/iap/validate").isEmpty)
    }

    func testAccountTokenIsUserIdWhenUUIDElseCustomerId() async throws {
        server.standard(customerId: "6F1C1E1A-1111-4B8E-9A51-0E6C3BFA0001")
        store.outcome = .cancelled
        try configure()

        let uuidUser = "0B7E2C55-4A57-4C1B-8E71-6A0F6E3B9C10"
        try await Subfay.identify(appUserId: uuidUser)
        _ = try await Subfay.purchase(productId: "p")
        XCTAssertEqual(store.purchases.last?.token, UUID(uuidString: uuidUser))

        try await Subfay.identify(appUserId: "ilyas@example.com")
        _ = try await Subfay.purchase(productId: "p")
        XCTAssertEqual(store.purchases.last?.token, UUID(uuidString: "6F1C1E1A-1111-4B8E-9A51-0E6C3BFA0001"))
    }

    func testPurchasePlanNeedsStoreProduct() async throws {
        server.standard()
        try configure()
        try await Subfay.identify(appUserId: "u1")
        let plan = OfferingPlan(identifier: "empty", displayName: "Empty", products: [])
        do {
            _ = try await Subfay.purchase(plan: plan)
            XCTFail("expected validationError")
        } catch SubfayError.validationError {}
    }

    func testRestoreValidatesEachTransaction() async throws {
        server.standard()
        server.on("POST", "/iap/validate") { request in
            let valid = request.body?["transactionId"] as? String == "good"
            return (200, ["success": true, "data": ["isValid": valid, "errorMessage": valid ? NSNull() as Any : "Refunded" as Any]], [:])
        }
        store.current = [
            StoreTransaction(id: "good", originalId: "good", productId: "pro_monthly"),
            StoreTransaction(id: "bad", originalId: "bad", productId: "pro_yearly"),
            StoreTransaction(id: "good", originalId: "good", productId: "pro_monthly")
        ]
        try configure()
        try await Subfay.identify(appUserId: "u1")

        let result = try await Subfay.restorePurchases()
        XCTAssertEqual(store.synced, 1)
        XCTAssertEqual(result.items.count, 2)
        XCTAssertEqual(result.validCount, 1)
        XCTAssertEqual(store.finished, ["good"])
    }

    func testUnfinishedTransactionsAreValidatedAfterIdentify() async throws {
        server.standard()
        server.on("POST", "/iap/validate", data: ["isValid": true])
        store.unfinished = [StoreTransaction(id: "late", originalId: "late", productId: "pro_monthly")]
        try configure()
        try await Subfay.identify(appUserId: "u1")

        for _ in 0..<50 where store.finished.isEmpty {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(store.finished, ["late"])
    }

    // MARK: Offerings

    func testOfferingUsesCustomerIdAndStorePrices() async throws {
        server.standard()
        server.on("GET", "/offerings/current", data: [
            "currentPlan": NSNull(),
            "plans": [[
                "identifier": "pro", "displayName": "Pro", "planType": "subscription", "grade": 2, "position": 0,
                "products": [["storeProductId": "pro_monthly", "name": "Pro", "type": "subscription"]]
            ]],
            "paywall": ["template": "single", "config": "{\"version\":1,\"template\":\"single\",\"content\":{\"footer\":{\"termsUrl\":\"https://example.com/terms\",\"privacyUrl\":\"https://example.com/privacy\"}}}"]
        ])
        store.products = [StoreProduct(id: "pro_monthly", displayName: "Pro", displayPrice: "₺99,99", price: 99.99, currencyCode: "TRY", kind: .autoRenewable)]
        try configure()
        try await Subfay.identify(appUserId: "u1")

        let paywall = try await Subfay.getPaywall()
        let call = try XCTUnwrap(server.calls("GET", "/offerings/current").first)
        XCTAssertEqual(call.query, "customerId=6f1c1e1a-1111-4b8e-9a51-0e6c3bfa0001")
        XCTAssertEqual(paywall.template, "single")
        XCTAssertEqual(paywall.price(for: paywall.plans[0]), "₺99,99")
        XCTAssertTrue(paywall.canPurchase)
        XCTAssertFalse(paywall.isMissingLegalLinks)
    }

    func testNoCurrentOfferingIsNil() async throws {
        server.on("GET", "/offerings/current") { _ in (404, ["success": false, "error": "No current offering"], [:]) }
        try configure()
        let offering = try await Subfay.getCurrentOffering()
        XCTAssertNil(offering)
        XCTAssertNil(server.calls("GET", "/offerings/current").first?.query)
    }

    // MARK: Balances and errors

    func testConsumeAndErrorMapping() async throws {
        server.standard()
        server.on("POST", "/customers/me/balances/coins/consume") { request in
            if (request.body?["amount"] as? Int ?? 0) > 10 {
                return (400, ["success": false, "error": "Insufficient balance", "errorCode": "INSUFFICIENT_BALANCE"], [:])
            }
            return (200, ["success": true, "data": ["newBalance": 5]], [:])
        }
        server.on("GET", "/customers/me/balances") { _ in (429, ["success": false, "error": "slow down"], ["Retry-After": "7"]) }
        try configure()
        try await Subfay.identify(appUserId: "u1")

        let balance = try await Subfay.consume(productId: "coins", amount: 3, idempotencyKey: "level-1")
        XCTAssertEqual(balance, 5)
        let consume = try XCTUnwrap(server.calls("POST", "/customers/me/balances/coins/consume").first)
        XCTAssertEqual(consume.body?["idempotencyKey"] as? String, "level-1")

        do {
            _ = try await Subfay.consume(productId: "coins", amount: 50, idempotencyKey: "level-2")
            XCTFail("expected insufficientBalance")
        } catch SubfayError.insufficientBalance {}

        do {
            _ = try await Subfay.getBalances()
            XCTFail("expected rateLimited")
        } catch SubfayError.rateLimited(let retry) {
            XCTAssertEqual(retry, 7)
        }

        do {
            _ = try await Subfay.consume(productId: "coins", amount: 0, idempotencyKey: "x")
            XCTFail("expected validationError")
        } catch SubfayError.validationError {}
    }

    func testDotNetDates() {
        XCTAssertNotNil(SubfayDate.parse("2026-12-18T10:20:30.1234567Z"))
        XCTAssertNotNil(SubfayDate.parse("2026-12-18T10:20:30"))
        XCTAssertNotNil(SubfayDate.parse("2026-12-18T10:20:30.12+03:00"))
        XCTAssertEqual(SubfayDate.parse("2026-12-18T10:20:30"), SubfayDate.parse("2026-12-18T10:20:30Z"))
    }
}
