import Foundation
import Combine

/// Subfay Swift SDK
/// Provides seamless entitlement management for iOS apps
public final class Subfay {

    // MARK: - Singleton

    public static let shared = Subfay()
    private init() {}

    // MARK: - Configuration

    private var configuration: Configuration?
    var apiClient: APIClient?
    private var cacheManager: CacheManager?

    /// Configure the SDK with API credentials
    /// - Parameters:
    ///   - apiKey: Your API key from Subfay dashboard
    ///   - environment: The environment (.production or .sandbox)
    ///   - options: Optional configuration options
    public static func configure(
        apiKey: String,
        environment: Environment = .production,
        options: ConfigOptions = ConfigOptions()
    ) {
        let config = Configuration(
            apiKey: apiKey,
            environment: environment,
            options: options
        )

        shared.configuration = config
        shared.apiClient = APIClient(configuration: config)
        shared.cacheManager = CacheManager(configuration: config)

        SubfayLogger.shared.log("SDK configured for \(environment)", level: .info)
    }

    // MARK: - Customer Management

    private var currentCustomer: Customer?

    /// Identify the current user
    /// - Parameter externalUserId: Your app's user identifier
    /// - Returns: The identified customer
    @discardableResult
    public static func identify(externalUserId: String) async throws -> Customer {
        try shared.ensureConfigured()

        SubfayLogger.shared.log("Identifying user: \(externalUserId)", level: .debug)

        let customer = try await shared.authenticate(externalUserId: externalUserId)

        // Fetch entitlements after identification
        try await syncEntitlements()

        return customer
    }

    /// Get the currently identified customer
    /// - Returns: The current customer, or nil if not identified
    public static func getCurrentCustomer() -> Customer? {
        return shared.currentCustomer ?? shared.cacheManager?.loadCustomer()
    }

    /// The value to put into a store purchase so Apple's own notifications name
    /// the user: StoreKit 2's `.appAccountToken(_:)`. It is the Subfay customer
    /// id and holds no personal data.
    /// - Throws: `SubfayError.authenticationError` if no customer is identified
    public static func getStoreAccountToken() throws -> UUID {
        try shared.ensureConfigured()

        // Older versions cached a made-up customer id, with no token next to it.
        guard shared.cacheManager?.loadToken() != nil,
              let customer = getCurrentCustomer(),
              let token = UUID(uuidString: customer.id) else {
            throw SubfayError.authenticationError(message: "No customer identified. Call identify() first.")
        }
        return token
    }

    /// Logout the current user
    public static func logout() {
        shared.currentCustomer = nil
        shared.cacheManager?.clearAll()
        shared.entitlementsSubject.send([])
        SubfayLogger.shared.log("User logged out", level: .info)
    }

    // MARK: - Entitlements

    private let entitlementsSubject = CurrentValueSubject<[String], Never>([])

    /// Get all entitlements for the current user
    /// - Returns: Array of entitlement keys
    public static func getEntitlements() async throws -> [String] {
        try shared.ensureConfigured()

        guard let customer = getCurrentCustomer() else {
            throw SubfayError.authenticationError(message: "No customer identified. Call identify() first.")
        }

        // Try cache first
        if let cached = shared.cacheManager?.loadEntitlements(),
           !shared.cacheManager!.isCacheExpired() {
            SubfayLogger.shared.log("Entitlements loaded from cache", level: .debug)
            return cached
        }

        // Fetch from server
        return try await shared.fetchEntitlementsFromServer(customer: customer)
    }

    /// Check if user has a specific entitlement
    /// - Parameter key: The entitlement key to check
    /// - Returns: True if user has the entitlement
    public static func hasEntitlement(_ key: String) async throws -> Bool {
        let entitlements = try await getEntitlements()
        return entitlements.contains(key)
    }

    /// Observe entitlement changes in real-time
    /// - Parameter callback: Called whenever entitlements change
    /// - Returns: AnyCancellable to manage the subscription
    public static func observeEntitlements(
        _ callback: @escaping ([String]) -> Void
    ) -> AnyCancellable {
        return shared.entitlementsSubject
            .removeDuplicates()
            .sink { entitlements in
                callback(entitlements)
            }
    }

    /// Publisher for reactive programming with Combine
    public static var entitlementsPublisher: AnyPublisher<[String], Never> {
        return shared.entitlementsSubject
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    /// Manually sync entitlements from server
    /// - Returns: Updated entitlements
    @discardableResult
    public static func syncEntitlements() async throws -> [String] {
        try shared.ensureConfigured()

        guard let customer = getCurrentCustomer() else {
            throw SubfayError.authenticationError(message: "No customer identified")
        }

        return try await shared.fetchEntitlementsFromServer(customer: customer)
    }

    // MARK: - Private Methods

    private func ensureConfigured() throws {
        guard configuration != nil else {
            throw SubfayError.invalidConfiguration(
                message: "SDK not configured. Call Subfay.configure() first."
            )
        }
    }

    private func authenticate(externalUserId: String) async throws -> Customer {
        guard let apiClient = apiClient, let cacheManager = cacheManager else {
            throw SubfayError.invalidConfiguration(message: "API client not initialized")
        }

        let (customer, token) = try await apiClient.identify(
            externalUserId: externalUserId,
            deviceId: cacheManager.deviceId()
        )

        // Another user's entitlements must not leak into this one.
        if Subfay.getCurrentCustomer()?.externalId != externalUserId {
            cacheManager.clearAll()
            entitlementsSubject.send([])
        }

        currentCustomer = customer
        cacheManager.saveSession(customer, token: token)
        return customer
    }

    /// Runs with the cached token; identifies again if it is missing or rejected (it expires).
    private func requestEntitlements(_ apiClient: APIClient, customer: Customer) async throws -> [String] {
        guard let cacheManager = cacheManager else {
            throw SubfayError.invalidConfiguration(message: "Cache not initialized")
        }

        if let token = cacheManager.loadToken() {
            do {
                return try await apiClient.fetchEntitlements(token: token, deviceId: cacheManager.deviceId())
            } catch SubfayError.serverError(statusCode: 401, _) {
                SubfayLogger.shared.log("Customer token rejected; identifying again", level: .debug)
            }
        }

        _ = try await authenticate(externalUserId: customer.externalId)
        guard let token = cacheManager.loadToken() else {
            throw SubfayError.authenticationError(message: "No customer identified")
        }
        return try await apiClient.fetchEntitlements(token: token, deviceId: cacheManager.deviceId())
    }

    private func fetchEntitlementsFromServer(customer: Customer) async throws -> [String] {
        guard let apiClient = apiClient else {
            throw SubfayError.invalidConfiguration(message: "API client not initialized")
        }

        SubfayLogger.shared.log("Fetching entitlements from server", level: .debug)

        let entitlements = try await requestEntitlements(apiClient, customer: customer)

        // Update cache
        cacheManager?.saveEntitlements(entitlements)

        // Notify observers
        entitlementsSubject.send(entitlements)

        SubfayLogger.shared.log("Entitlements updated: \(entitlements)", level: .info)

        return entitlements
    }
}

// MARK: - Models

public struct Customer: Codable {
    public let id: String
    public let externalId: String
    public let email: String?
    public let displayName: String?
}

public struct Configuration {
    let apiKey: String
    let environment: Environment
    let options: ConfigOptions
}

public struct ConfigOptions {
    public let cacheExpiration: TimeInterval
    public let automaticSync: Bool
    public let logLevel: LogLevel
    public let timeout: TimeInterval
    public let baseURL: String?

    public init(
        cacheExpiration: TimeInterval = 3600, // 1 hour
        automaticSync: Bool = true,
        logLevel: LogLevel = .info,
        timeout: TimeInterval = 30,
        baseURL: String? = nil
    ) {
        self.cacheExpiration = cacheExpiration
        self.automaticSync = automaticSync
        self.logLevel = logLevel
        self.timeout = timeout
        self.baseURL = baseURL
    }
}

public enum Environment {
    case production
    case sandbox

    var baseURL: String {
        switch self {
        // Same host: the backend reads the environment from the key (pk_test_ / pk_live_).
        case .production, .sandbox:
            return "https://api.subfay.com"
        }
    }
}

public enum LogLevel: Int {
    case verbose = 0
    case debug = 1
    case info = 2
    case warning = 3
    case error = 4
    case none = 5
}

// MARK: - Errors

public enum SubfayError: LocalizedError {
    case networkError(message: String)
    case authenticationError(message: String)
    case invalidConfiguration(message: String)
    case serverError(statusCode: Int, message: String)
    case cacheError(message: String)
    case unknown(error: Error)

    public var errorDescription: String? {
        switch self {
        case .networkError(let message):
            return "Network error: \(message)"
        case .authenticationError(let message):
            return "Authentication error: \(message)"
        case .invalidConfiguration(let message):
            return "Configuration error: \(message)"
        case .serverError(let statusCode, let message):
            return "Server error (\(statusCode)): \(message)"
        case .cacheError(let message):
            return "Cache error: \(message)"
        case .unknown(let error):
            return "Unknown error: \(error.localizedDescription)"
        }
    }
}

// MARK: - API Client

internal class APIClient {
    private let configuration: Configuration
    private let session: URLSession

    init(configuration: Configuration, sessionConfiguration config: URLSessionConfiguration = .default) {
        self.configuration = configuration

        config.timeoutIntervalForRequest = configuration.options.timeout
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: config)
    }

    /// Returns the backend's customer and the token that authorises their requests.
    func identify(externalUserId: String, deviceId: String) async throws -> (Customer, token: String) {
        let body = try JSONEncoder().encode(["externalId": externalUserId, "deviceId": deviceId])
        let identity: Identity = try await send("POST", "/customers/identify", deviceId: deviceId, body: body)

        let customer = Customer(
            id: identity.customerId,
            externalId: externalUserId,
            email: nil,
            displayName: nil
        )
        return (customer, token: identity.token)
    }

    func fetchEntitlements(token: String, deviceId: String) async throws -> [String] {
        let entitlements: [Entitlement] = try await send(
            "GET", "/customers/me/entitlements", deviceId: deviceId, token: token
        )

        // An overlapping renewal arrives as two grants of the same key.
        var seen = Set<String>()
        return entitlements.filter { $0.isActive && seen.insert($0.key).inserted }.map { $0.key }
    }

    private func send<T: Decodable>(
        _ method: String,
        _ path: String,
        deviceId: String,
        token: String? = nil,
        body: Data? = nil
    ) async throws -> T {
        let baseURL = configuration.options.baseURL ?? configuration.environment.baseURL
        let urlString = baseURL + path

        guard let url = URL(string: urlString) else {
            throw SubfayError.invalidConfiguration(message: "Invalid URL: \(urlString)")
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.setValue(deviceId, forHTTPHeaderField: "X-Device-Id")
        if let token = token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.setValue(configuration.apiKey, forHTTPHeaderField: "X-API-Key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Subfay/iOS/1.0.0", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw SubfayError.networkError(message: "Invalid response")
        }

        guard (200...299).contains(httpResponse.statusCode) else {
            let errorMessage = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw SubfayError.serverError(
                statusCode: httpResponse.statusCode,
                message: errorMessage
            )
        }

        return try JSONDecoder().decode(Envelope<T>.self, from: data).data
    }

    private struct Envelope<T: Decodable>: Decodable {
        let data: T
    }

    private struct Identity: Decodable {
        let customerId: String
        let token: String
    }

    private struct Entitlement: Decodable {
        let key: String
        let isActive: Bool
    }
}

// MARK: - Cache Manager

internal class CacheManager {
    private let configuration: Configuration
    private let userDefaults = UserDefaults.standard

    private enum Keys {
        static let customer = "subfay_customer"
        static let token = "subfay_token"
        static let deviceId = "subfay_device_id"
        static let entitlements = "subfay_entitlements"
        static let lastSync = "subfay_last_sync"
    }

    init(configuration: Configuration) {
        self.configuration = configuration
    }

    func saveSession(_ customer: Customer, token: String) {
        if let encoded = try? JSONEncoder().encode(customer) {
            userDefaults.set(encoded, forKey: Keys.customer)
            userDefaults.set(token, forKey: Keys.token)
        }
    }

    func loadToken() -> String? {
        return userDefaults.string(forKey: Keys.token)
    }

    /// The backend binds the token to a device, so this id outlives logout.
    func deviceId() -> String {
        if let existing = userDefaults.string(forKey: Keys.deviceId) {
            return existing
        }
        let id = UUID().uuidString
        userDefaults.set(id, forKey: Keys.deviceId)
        return id
    }

    func loadCustomer() -> Customer? {
        guard let data = userDefaults.data(forKey: Keys.customer) else {
            return nil
        }
        return try? JSONDecoder().decode(Customer.self, from: data)
    }

    func saveEntitlements(_ entitlements: [String]) {
        userDefaults.set(entitlements, forKey: Keys.entitlements)
        userDefaults.set(Date(), forKey: Keys.lastSync)
    }

    func loadEntitlements() -> [String]? {
        return userDefaults.stringArray(forKey: Keys.entitlements)
    }

    func isCacheExpired() -> Bool {
        guard let lastSync = userDefaults.object(forKey: Keys.lastSync) as? Date else {
            return true
        }

        let elapsed = Date().timeIntervalSince(lastSync)
        return elapsed > configuration.options.cacheExpiration
    }

    func clearAll() {
        userDefaults.removeObject(forKey: Keys.customer)
        userDefaults.removeObject(forKey: Keys.token)
        userDefaults.removeObject(forKey: Keys.entitlements)
        userDefaults.removeObject(forKey: Keys.lastSync)
    }
}

// MARK: - Logger

internal class SubfayLogger {
    static let shared = SubfayLogger()
    private init() {}

    private var logLevel: LogLevel = .info

    func setLogLevel(_ level: LogLevel) {
        self.logLevel = level
    }

    func log(_ message: String, level: LogLevel) {
        guard level.rawValue >= logLevel.rawValue else { return }

        let prefix: String
        switch level {
        case .verbose: prefix = "💬"
        case .debug: prefix = "🔍"
        case .info: prefix = "ℹ️"
        case .warning: prefix = "⚠️"
        case .error: prefix = "❌"
        case .none: return
        }

        print("\(prefix) [Subfay] \(message)")
    }
}

// MARK: - SwiftUI Helpers

#if canImport(SwiftUI)
import SwiftUI

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension View {
    /// Show content only if user has the specified entitlement
    public func requiresEntitlement(_ key: String) -> some View {
        modifier(EntitlementModifier(entitlementKey: key))
    }
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct EntitlementModifier: ViewModifier {
    let entitlementKey: String
    @State private var hasEntitlement = false
    @State private var isLoading = true

    func body(content: Content) -> some View {
        Group {
            if isLoading {
                ProgressView()
            } else if hasEntitlement {
                content
            } else {
                Text("Premium feature")
                    .foregroundColor(.secondary)
            }
        }
        .task {
            await checkEntitlement()
        }
    }

    private func checkEntitlement() async {
        do {
            hasEntitlement = try await Subfay.hasEntitlement(entitlementKey)
        } catch {
            SubfayLogger.shared.log("Error checking entitlement: \(error)", level: .error)
        }
        isLoading = false
    }
}
#endif
