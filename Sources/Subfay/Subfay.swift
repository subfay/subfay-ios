import Foundation
#if canImport(Combine)
import Combine
#endif

/// The Subfay SDK: customers, entitlements, App Store purchases, restore,
/// offerings with the dashboard paywall, and consumable balances.
///
/// The SDK runs the purchase itself with StoreKit 2. Your app passes the API
/// key and the plan the user picked; Subfay's server asks Apple whether the
/// purchase is real and decides what it unlocks. Nothing the app or the device
/// says about a purchase is trusted.
///
/// ```swift
/// try Subfay.configure(apiKey: "pk_live_…")
/// try await Subfay.identify(appUserId: user.id)
/// let result = try await Subfay.purchase(plan: plan)
/// ```
public final class Subfay {
    /// The SDK version, also sent in the User-Agent.
    public static let version = "2.0.0"

    static let shared = Subfay()
    let lock = NSLock()
    var client: SubfayClient?

    private init() {}

    static func requireClient() throws -> SubfayClient {
        shared.lock.lock()
        defer { shared.lock.unlock() }
        guard let client = shared.client else { throw SubfayError.notConfigured }
        return client
    }

    // MARK: - Lifecycle

    /// Configures the SDK. Call once at launch, before anything else. Restores
    /// the previous session, so paid content shows on the first frame, and
    /// starts listening for App Store transactions that complete later.
    ///
    /// - Parameters:
    ///   - apiKey: The publishable key (`pk_live_…` or `pk_test_…`). A secret
    ///     `sk_` key is refused: anyone can read it out of an app.
    ///   - environment: Must match the key.
    ///   - options: Optional settings.
    public static func configure(
        apiKey: String,
        environment: Environment = .production,
        options: ConfigOptions = ConfigOptions()
    ) throws {
        try configure(apiKey: apiKey, environment: environment, options: options, store: nil, transport: nil)
    }

    /// Configures the SDK with a custom store or HTTP layer. For tests.
    public static func configure(
        apiKey: String,
        environment: Environment,
        options: ConfigOptions,
        store: StoreBridge?,
        transport: HTTPTransport?
    ) throws {
        try validateKey(apiKey, environment: environment)
        let client = SubfayClient(
            apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
            environment: environment,
            options: options,
            store: store ?? defaultStore(options),
            transport: transport ?? URLSessionTransport(timeout: options.timeout))
        shared.lock.lock()
        let old = shared.client
        shared.client = client
        shared.lock.unlock()
        old?.shutdown()
        client.start()
    }

    private static func defaultStore(_ options: ConfigOptions) -> StoreBridge? {
        guard options.handlesStoreTransactions else { return nil }
        #if canImport(StoreKit)
        if #available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *) {
            return StoreKit2Store()
        }
        #endif
        return nil
    }

    public static var isConfigured: Bool { (try? requireClient()) != nil }

    /// Clears the customer and cached entitlements. The SDK stays configured.
    public static func logout() {
        (try? requireClient())?.logout()
    }

    // MARK: - Customer

    /// Identifies the user with your own user id and fetches their
    /// entitlements. Safe to call on every launch: the same id is always the
    /// same customer. Purchases are recorded under this id.
    @discardableResult
    public static func identify(appUserId: String) async throws -> Customer {
        try await requireClient().identify(appUserId)
    }

    @available(*, deprecated, renamed: "identify(appUserId:)")
    @discardableResult
    public static func identify(externalUserId: String) async throws -> Customer {
        try await identify(appUserId: externalUserId)
    }

    /// The identified user, or nil before `identify`.
    public static func getCurrentCustomer() -> Customer? {
        (try? requireClient())?.identity
    }

    /// The full profile (email, locale…). Cached after the first call.
    public static func getCustomerProfile(refresh: Bool = false) async throws -> CustomerProfile {
        try await requireClient().customerProfile(refresh: refresh)
    }

    public static func updateCustomer(_ update: CustomerUpdate) async throws -> CustomerProfile {
        try await requireClient().updateCustomer(update)
    }

    /// The value put into every purchase as `appAccountToken`, so Apple's
    /// server notifications name the right user even when two app accounts
    /// share one Apple ID: your app user id when it is a UUID, otherwise
    /// Subfay's customer id. Nil before `identify`.
    public static var appAccountToken: UUID? { (try? requireClient())?.accountToken }

    // MARK: - Entitlements

    /// Active entitlement keys. Served from cache and refreshed first when
    /// older than `ConfigOptions.staleAfter`. Empty before `identify`.
    public static func getEntitlements() async throws -> [String] {
        try await requireClient().entitlementKeys()
    }

    /// Active entitlements with their expiry dates.
    public static func getEntitlementDetails() async throws -> [EntitlementInfo] {
        try await requireClient().entitlementDetails()
    }

    public static func hasEntitlement(_ key: String) async throws -> Bool {
        try await getEntitlements().contains(key)
    }

    /// Fetches entitlements now. When offline the cached ones are kept and
    /// `isStale` is set instead of throwing: a user who paid keeps access.
    @discardableResult
    public static func syncEntitlements() async throws -> [String] {
        try await requireClient().syncEntitlements()
    }

    /// Refreshes entitlements when the cache is older than `staleAfter`.
    /// Call it when the app comes to the foreground. Never throws.
    public static func refreshIfStale() async {
        await (try? requireClient())?.refreshIfStale()
    }

    /// True when the entitlements on hand were not confirmed by the server
    /// this session (restored from disk, or the last refresh failed).
    public static var isStale: Bool { (try? requireClient())?.isStale ?? false }

    #if canImport(Combine)
    /// Calls `callback` on the main thread whenever the active set changes.
    public static func observeEntitlements(_ callback: @escaping ([String]) -> Void) -> AnyCancellable {
        entitlementsPublisher.sink(receiveValue: callback)
    }

    /// The active entitlement keys, delivered on the main thread.
    public static var entitlementsPublisher: AnyPublisher<[String], Never> {
        subject.removeDuplicates().receive(on: DispatchQueue.main).eraseToAnyPublisher()
    }

    static let subject = CurrentValueSubject<[String], Never>([])
    #endif

    static func publish(_ keys: [String]) {
        #if canImport(Combine)
        subject.send(keys)
        #endif
    }

    // MARK: - Purchases

    /// Buys a plan from the current offering: shows the App Store sheet, has
    /// Subfay's server confirm the purchase with Apple, then finishes the
    /// transaction and refreshes entitlements.
    public static func purchase(plan: OfferingPlan) async throws -> PurchaseResult {
        guard let productId = plan.storeProductId, !productId.isEmpty else {
            throw SubfayError.validationError(message: "Plan '\(plan.identifier)' has no store product.", code: nil)
        }
        return try await purchase(productId: productId)
    }

    /// Buys an App Store product by its id. See `purchase(plan:)`.
    public static func purchase(productId: String) async throws -> PurchaseResult {
        try await requireClient().purchase(productId: productId)
    }

    /// Restores purchases: refreshes this Apple ID's transactions with the App
    /// Store, has the server check each one, and refreshes entitlements. Call
    /// it from a "Restore purchases" button; it may ask the user to sign in.
    public static func restorePurchases() async throws -> RestoreResult {
        try await requireClient().restore()
    }

    /// Validates a transaction your own StoreKit code took. Only needed with
    /// `handlesStoreTransactions: false`.
    public static func validatePurchase(transactionId: String) async throws -> ValidatePurchaseResult {
        try await requireClient().validateExternal(transactionId: transactionId)
    }

    // MARK: - Offerings & paywall

    /// The current offering: plans, the user's plan and the paywall design.
    /// Nil when no offering is marked current. Works before `identify`.
    public static func getCurrentOffering() async throws -> CurrentOffering? {
        try await requireClient().currentOffering()
    }

    /// App Store products by id, with the user's localized prices.
    public static func storeProducts(for ids: [String]) async throws -> [String: StoreProduct] {
        try await requireClient().storeProducts(ids)
    }

    /// The current offering with App Store prices, ready to draw.
    public static func getPaywall() async throws -> PaywallState {
        let client = try requireClient()
        let offering = try await client.currentOffering()
        var prices: [String: StoreProduct] = [:]
        if let offering = offering {
            prices = (try? await client.storeProducts(offering.storeProductIds)) ?? [:]
        }
        return PaywallState(offering: offering, prices: prices)
    }

    // MARK: - Balances

    /// Consumable balances (coins, credits). Never cached.
    public static func getBalances() async throws -> [ConsumableBalance] {
        try await requireClient().balances()
    }

    /// One product's balance; 0 when there is none.
    public static func getBalance(productId: String) async throws -> Int64 {
        try await requireClient().balance(productId)
    }

    /// Spends from a balance and returns the new balance. `idempotencyKey`
    /// names the action (e.g. "unlock-level-12") so a retry is not charged twice.
    public static func consume(productId: String, amount: Int64, idempotencyKey: String, reason: String? = nil) async throws -> Int64 {
        try await requireClient().consume(productId: productId, amount: amount, idempotencyKey: idempotencyKey, reason: reason)
    }
}

// MARK: - Implementation

final class SubfayClient {
    private static let sessionKey = "subfay_session_v2"
    private static let deviceIdKey = "subfay_device_id"
    private static let legacyKeys = ["subfay_customer", "subfay_entitlements", "subfay_last_sync"]

    let environment: Subfay.Environment
    let options: ConfigOptions
    let api: APIClient
    let store: StoreBridge?
    private let storage: SubfayStorage

    private let lock = NSLock()
    private var _identity: Customer?
    private var tokenExpiresAt: Date?
    private var profile: CustomerProfile?
    private var details: [EntitlementInfo] = []
    private var syncedAt: Date = .distantPast
    private var _isStale = false
    private var purchasing = Set<String>()
    private var listener: Task<Void, Never>?
    private var authTask: (externalId: String, task: Task<Customer, Error>)?

    init(apiKey: String, environment: Subfay.Environment, options: ConfigOptions, store: StoreBridge?, transport: HTTPTransport) {
        self.environment = environment
        self.options = options
        self.store = store
        storage = options.storage ?? UserDefaultsStorage()
        api = APIClient(apiKey: apiKey, baseURL: options.baseURL ?? environment.baseURL, transport: transport)
    }

    func start() {
        api.deviceId = loadOrCreateDeviceId()
        restoreSession()
        log("SDK \(Subfay.version) configured for \(environment.rawValue)", .info)

        guard let store = store else { return }
        let stream = store.transactionUpdates()
        listener = Task { [weak self] in
            for await transaction in stream {
                guard let self = self, !Task.isCancelled else { break }
                await self.handleBackground(transaction)
            }
        }
    }

    func shutdown() {
        listener?.cancel()
    }

    var identity: Customer? { locked { _identity } }
    var isStale: Bool { locked { _isStale } }

    var accountToken: UUID? {
        guard let identity = identity else { return nil }
        return UUID(uuidString: identity.externalId) ?? UUID(uuidString: identity.id)
    }

    // MARK: Customer

    func identify(_ appUserId: String) async throws -> Customer {
        let id = appUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        if id.isEmpty { throw SubfayError.validationError(message: "A user id is required.", code: nil) }
        log("Identifying user \(id)", .debug)

        let sameUser = identity?.externalId == id
        let customer = try await authenticate(id)
        if !sameUser {
            // Another user's entitlements must not leak into this one.
            locked {
                details = []
                syncedAt = .distantPast
                profile = nil
            }
            setKeys([])
        }
        try await syncEntitlements()

        // Purchases that finished while nobody was identified, or whose
        // validation failed last time.
        if let store = store {
            Task { [weak self] in
                for transaction in await store.unfinishedTransactions() {
                    await self?.handleBackground(transaction)
                }
            }
        }
        return customer
    }

    func logout() {
        locked {
            _identity = nil
            tokenExpiresAt = nil
            profile = nil
            details = []
            syncedAt = .distantPast
            _isStale = false
        }
        api.token = nil
        storage.remove(forKey: Self.sessionKey)
        setKeys([])
        log("User logged out", .info)
    }

    func customerProfile(refresh: Bool) async throws -> CustomerProfile {
        try requireIdentity()
        if !refresh, let cached = locked({ profile }) { return cached }
        let result: CustomerProfile? = try await customerCall { try await self.api.get("/customers/me", customer: true) as CustomerProfile? }
        guard let value = result else { throw SubfayError.serverError(statusCode: 200, message: "Empty profile.") }
        locked { profile = value }
        return value
    }

    func updateCustomer(_ update: CustomerUpdate) async throws -> CustomerProfile {
        try requireIdentity()
        let result: CustomerProfile? = try await customerCall { try await self.api.patch("/customers/me", body: update, customer: true) as CustomerProfile? }
        guard let value = result else { throw SubfayError.serverError(statusCode: 200, message: "Empty profile.") }
        locked { profile = value }
        return value
    }

    // MARK: Entitlements

    func entitlementKeys() async throws -> [String] {
        await refreshIfStale()
        return locked { details.map(\.key) }
    }

    func entitlementDetails() async throws -> [EntitlementInfo] {
        await refreshIfStale()
        return locked { details }
    }

    @discardableResult
    func syncEntitlements() async throws -> [String] {
        try requireIdentity()
        do {
            let items: [EntitlementInfo]? = try await customerCall {
                try await self.api.get("/customers/me/entitlements", customer: true) as [EntitlementInfo]?
            }
            let active = Self.keepFurthestExpiry((items ?? []).filter { $0.isActive && !$0.key.isEmpty })
            locked {
                details = active
                syncedAt = Date()
                _isStale = false
            }
            setKeys(active.map(\.key))
            persist()
            return active.map(\.key)
        } catch let error as SubfayError where error.isTransient {
            log("Entitlement refresh failed, keeping cache: \(error.localizedDescription)", .warning)
            return locked {
                _isStale = true
                return details.map(\.key)
            }
        }
    }

    func refreshIfStale() async {
        let due = locked { _identity != nil && Date().timeIntervalSince(syncedAt) >= options.staleAfter }
        if due { _ = try? await syncEntitlements() }
    }

    // MARK: Purchases

    func purchase(productId: String) async throws -> PurchaseResult {
        let id = productId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let store = store else {
            throw SubfayError.invalidConfiguration(
                message: "Purchases are off (handlesStoreTransactions is false, or StoreKit 2 is unavailable). Validate with validatePurchase(transactionId:).")
        }
        guard let identity = identity else { throw SubfayError.notIdentified }
        let started: Bool = locked { purchasing.insert(id).inserted }
        guard started else { throw SubfayError.purchaseInProgress }
        defer { locked { _ = purchasing.remove(id) } }

        log("Purchasing \(id)", .debug)
        switch try await store.purchase(productId: id, accountToken: accountToken) {
        case .cancelled:
            return .cancelled
        case .pending:
            return .pending
        case .success(let transaction):
            let verdict = try await validate(transaction.id, appUserId: identity.externalId)
            if verdict.isValid {
                await store.finish(transactionId: transaction.id)
                await syncAfterPurchase()
                return .purchased(verdict)
            }
            log("Server rejected transaction \(transaction.id): \(verdict.errorMessage ?? "no reason")", .warning)
            return .rejected(verdict)
        }
    }

    func restore() async throws -> RestoreResult {
        guard let store = store else {
            throw SubfayError.invalidConfiguration(message: "Purchases are off; restore needs StoreKit 2.")
        }
        guard let identity = identity else { throw SubfayError.notIdentified }

        try await store.syncWithAppStore()
        var items: [RestoreResult.Item] = []
        var seen = Set<String>()
        for transaction in await store.currentTransactions() where seen.insert(transaction.id).inserted {
            do {
                let verdict = try await validate(transaction.id, appUserId: identity.externalId)
                if verdict.isValid { await store.finish(transactionId: transaction.id) }
                items.append(.init(transactionId: transaction.id, productId: transaction.productId, result: verdict, error: nil))
            } catch let error as SubfayError {
                if case .authenticationError = error { throw error }
                items.append(.init(transactionId: transaction.id, productId: transaction.productId, result: nil, error: error))
            }
        }
        await syncAfterPurchase()
        return RestoreResult(items: items, entitlements: locked { details.map(\.key) })
    }

    func validateExternal(transactionId: String) async throws -> ValidatePurchaseResult {
        guard let identity = identity else { throw SubfayError.notIdentified }
        let verdict = try await validate(transactionId, appUserId: identity.externalId)
        if verdict.isValid { await syncAfterPurchase() }
        return verdict
    }

    /// A transaction that arrived outside `purchase`: validate, then finish.
    /// Left open when nobody is identified or the server cannot be reached, so
    /// it comes back on the next launch.
    func handleBackground(_ transaction: StoreTransaction) async {
        guard let identity = identity, let store = store else { return }
        if locked({ purchasing.contains(transaction.productId) }) { return }
        do {
            let verdict = try await validate(transaction.id, appUserId: identity.externalId)
            if verdict.isValid {
                await store.finish(transactionId: transaction.id)
                await syncAfterPurchase()
            }
        } catch {
            log("Could not validate transaction \(transaction.id) yet: \(error.localizedDescription)", .warning)
        }
    }

    private func validate(_ transactionId: String, appUserId: String) async throws -> ValidatePurchaseResult {
        log("Validating transaction \(transactionId)", .debug)
        let body = ValidateBody(platform: "ios", transactionId: transactionId, appUserId: appUserId)
        let result: ValidatePurchaseResult? = try await api.post("/iap/validate", body: body, customer: false)
        return result ?? ValidatePurchaseResult(isValid: false, errorMessage: "Empty response.")
    }

    private func syncAfterPurchase() async {
        guard identity != nil else { return }
        do {
            try await syncEntitlements()
        } catch {
            locked { _isStale = true }
        }
    }

    // MARK: Offerings

    func currentOffering() async throws -> CurrentOffering? {
        var path = "/offerings/current"
        if let id = identity?.id, UUID(uuidString: id) != nil {
            path += "?customerId=\(id)"
        }
        do {
            return try await api.get(path, customer: false)
        } catch SubfayError.notFound {
            return nil
        }
    }

    func storeProducts(_ ids: [String]) async throws -> [String: StoreProduct] {
        guard let store = store else { return [:] }
        let products = try await store.products(for: ids)
        return Dictionary(products.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    // MARK: Balances

    func balances() async throws -> [ConsumableBalance] {
        try requireIdentity()
        let result: [ConsumableBalance]? = try await customerCall { try await self.api.get("/customers/me/balances", customer: true) as [ConsumableBalance]? }
        return result ?? []
    }

    func balance(_ productId: String) async throws -> Int64 {
        try requireIdentity()
        let path = "/customers/me/balances/\(Self.escape(productId))"
        let result: ConsumableBalance? = try await customerCall { try await self.api.get(path, customer: true) as ConsumableBalance? }
        return result?.balance ?? 0
    }

    func consume(productId: String, amount: Int64, idempotencyKey: String, reason: String?) async throws -> Int64 {
        try requireIdentity()
        if productId.isEmpty { throw SubfayError.validationError(message: "A product id is required.", code: nil) }
        if amount <= 0 { throw SubfayError.validationError(message: "Amount must be positive.", code: nil) }
        if idempotencyKey.isEmpty { throw SubfayError.validationError(message: "An idempotency key is required.", code: nil) }
        let body = ConsumeBody(amount: amount, idempotencyKey: idempotencyKey, reason: reason)
        let path = "/customers/me/balances/\(Self.escape(productId))/consume"
        let result: BalanceOperation? = try await customerCall { try await self.api.post(path, body: body, customer: true) as BalanceOperation? }
        return result?.newBalance ?? 0
    }

    // MARK: Internals

    private func authenticate(_ externalId: String) async throws -> Customer {
        // Calls arriving together share one identify request.
        let task: Task<Customer, Error> = locked {
            if let running = authTask, running.externalId == externalId { return running.task }
            let created = Task { () -> Customer in
                let body = IdentifyBody(externalId: externalId, deviceId: self.api.deviceId)
                let response: IdentifyResponse? = try await self.api.post("/customers/identify", body: body, customer: false)
                guard let response = response, !response.token.isEmpty else {
                    throw SubfayError.serverError(statusCode: 200, message: "The identify response had no token.")
                }
                if let warning = response.deviceWarning { self.log("Device warning: \(warning)", .warning) }
                let customer = Customer(
                    id: response.customerId,
                    externalId: response.externalId?.isEmpty == false ? response.externalId! : externalId,
                    isNewCustomer: response.isNewCustomer ?? false)
                self.api.token = response.token
                self.locked {
                    self._identity = customer
                    self.tokenExpiresAt = response.expiresAt
                }
                self.persist()
                return customer
            }
            authTask = (externalId, created)
            return created
        }
        defer {
            locked {
                if let running = authTask, running.externalId == externalId { authTask = nil }
            }
        }
        return try await task.value
    }

    /// Runs a call that needs the customer token. The token lasts 24 hours;
    /// when it has run out, or the server rejects it, the same user is
    /// identified again and the call retried once.
    private func customerCall<T>(_ call: @escaping () async throws -> T) async throws -> T {
        let (externalId, expired): (String?, Bool) = locked {
            (_identity?.externalId, tokenExpiresAt.map { $0 <= Date().addingTimeInterval(60) } ?? false)
        }
        if let externalId = externalId, expired || (api.token ?? "").isEmpty {
            _ = try await authenticate(externalId)
        }
        do {
            return try await call()
        } catch SubfayError.authenticationError(let message) {
            guard let externalId = externalId else { throw SubfayError.authenticationError(message: message) }
            log("Customer token rejected; identifying again", .debug)
            _ = try await authenticate(externalId)
            return try await call()
        }
    }

    private func requireIdentity() throws {
        if identity == nil { throw SubfayError.notIdentified }
    }

    private func setKeys(_ keys: [String]) {
        Subfay.publish(keys)
    }

    private func loadOrCreateDeviceId() -> String {
        // The server binds the customer token to a device; without a stable id
        // it fingerprints the request, IP address included, and every network
        // change looks like a new device.
        if let existing = storage.string(forKey: Self.deviceIdKey), !existing.isEmpty { return existing }
        let id = UUID().uuidString.lowercased()
        storage.set(id, forKey: Self.deviceIdKey)
        return id
    }

    private func restoreSession() {
        // 1.0 kept a customer invented on the device; it never matched the server.
        for key in Self.legacyKeys { storage.remove(forKey: key) }
        guard let raw = storage.string(forKey: Self.sessionKey), let data = raw.data(using: .utf8) else { return }
        guard let session = try? JSONDecoder.subfay.decode(Session.self, from: data), !session.token.isEmpty else {
            storage.remove(forKey: Self.sessionKey)
            return
        }
        api.token = session.token
        locked {
            _identity = session.identity
            tokenExpiresAt = session.tokenExpiresAt
            details = session.entitlements
            syncedAt = session.syncedAt
            _isStale = true
        }
        setKeys(session.entitlements.map(\.key))
    }

    private func persist() {
        let session: Session? = locked {
            guard let identity = _identity, let token = api.token else { return nil }
            return Session(token: token, tokenExpiresAt: tokenExpiresAt, identity: identity, entitlements: details, syncedAt: syncedAt)
        }
        guard let session = session,
              let data = try? JSONEncoder.subfay.encode(session),
              let text = String(data: data, encoding: .utf8) else { return }
        storage.set(text, forKey: Self.sessionKey)
    }

    /// A renewal that overlaps the term it replaces arrives as two grants of
    /// one key; keep the one that lasts longest (nil expiry = lifetime).
    static func keepFurthestExpiry(_ items: [EntitlementInfo]) -> [EntitlementInfo] {
        var best: [String: EntitlementInfo] = [:]
        var order: [String] = []
        for item in items {
            guard let current = best[item.key] else {
                best[item.key] = item
                order.append(item.key)
                continue
            }
            guard let currentExpiry = current.expiresAt else { continue }
            if item.expiresAt == nil || item.expiresAt! > currentExpiry { best[item.key] = item }
        }
        return order.compactMap { best[$0] }
    }

    static func escape(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? value
    }

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    func log(_ message: String, _ level: LogLevel) {
        guard level >= options.logLevel, options.logLevel != .none else { return }
        print("[Subfay] \(message)")
    }

    // MARK: Wire models

    private struct Session: Codable {
        let token: String
        let tokenExpiresAt: Date?
        let identity: Customer
        let entitlements: [EntitlementInfo]
        let syncedAt: Date
    }

    private struct IdentifyBody: Encodable {
        let externalId: String
        let deviceId: String?
    }

    private struct IdentifyResponse: Decodable {
        let customerId: String
        let externalId: String?
        let token: String
        let isNewCustomer: Bool?
        let expiresAt: Date?
        let deviceWarning: String?
    }

    private struct ValidateBody: Encodable {
        let platform: String
        let transactionId: String
        let appUserId: String
    }

    private struct ConsumeBody: Encodable {
        let amount: Int64
        let idempotencyKey: String
        let reason: String?
    }

    private struct BalanceOperation: Decodable {
        let newBalance: Int64
    }
}
