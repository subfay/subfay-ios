import Foundation

/// Options for `Subfay.configure`. Every one has a sensible default.
public struct ConfigOptions {
    /// How long, in seconds, cached entitlements are trusted before
    /// `refreshIfStale()` fetches them again. Default 5 minutes.
    public var staleAfter: TimeInterval
    public var logLevel: LogLevel
    /// Request timeout in seconds.
    public var timeout: TimeInterval
    /// Overrides the API host, for staging or a local server.
    public var baseURL: String?
    /// Where the session (customer token, last entitlements, device id) is kept.
    /// Defaults to `UserDefaultsStorage`.
    public var storage: SubfayStorage?
    /// When true (the default) the SDK runs App Store purchases itself and
    /// listens for transactions that finish later (Ask to Buy, renewals,
    /// purchases interrupted by a crash). Turn off only if another library
    /// already finishes transactions; then validate them with
    /// `Subfay.validatePurchase(transactionId:)`.
    public var handlesStoreTransactions: Bool

    /// Kept for 1.0 compatibility; sets `staleAfter`.
    @available(*, deprecated, renamed: "staleAfter")
    public var cacheExpiration: TimeInterval {
        get { staleAfter }
        set { staleAfter = newValue }
    }

    public init(
        staleAfter: TimeInterval = 300,
        logLevel: LogLevel = .info,
        timeout: TimeInterval = 30,
        baseURL: String? = nil,
        storage: SubfayStorage? = nil,
        handlesStoreTransactions: Bool = true
    ) {
        self.staleAfter = staleAfter
        self.logLevel = logLevel
        self.timeout = timeout
        self.baseURL = baseURL
        self.storage = storage
        self.handlesStoreTransactions = handlesStoreTransactions
    }

    /// The 1.0 initializer. `automaticSync` no longer does anything: call
    /// `Subfay.refreshIfStale()` when the app comes to the foreground.
    @available(*, deprecated, message: "Use init(staleAfter:logLevel:timeout:baseURL:storage:handlesStoreTransactions:).")
    public init(
        cacheExpiration: TimeInterval,
        automaticSync: Bool = true,
        logLevel: LogLevel = .info,
        timeout: TimeInterval = 30,
        baseURL: String? = nil
    ) {
        self.init(staleAfter: cacheExpiration, logLevel: logLevel, timeout: timeout, baseURL: baseURL)
    }
}

public enum LogLevel: Int, Comparable {
    case verbose = 0
    case debug = 1
    case info = 2
    case warning = 3
    case error = 4
    case none = 5

    public static func < (lhs: LogLevel, rhs: LogLevel) -> Bool { lhs.rawValue < rhs.rawValue }
}

extension Subfay {
    /// Sandbox takes a `pk_test_` key, production a `pk_live_` key. There is one
    /// API host; the server reads the environment from the key.
    public enum Environment: String {
        case production
        case sandbox

        var baseURL: String { "https://api.subfay.com" }

        var keyPrefix: String { self == .sandbox ? "pk_test_" : "pk_live_" }
    }

    static func validateKey(_ apiKey: String, environment: Environment) throws {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty {
            throw SubfayError.invalidConfiguration(message: "An API key is required.")
        }
        if key.hasPrefix("sk_") {
            throw SubfayError.invalidConfiguration(
                message: "Refusing to use a secret key in an app. Pass the publishable pk_ key; the sk_ key belongs on your server only.")
        }
        if !key.hasPrefix("pk_") {
            throw SubfayError.invalidConfiguration(
                message: "Unrecognised API key '\(key.prefix(8))…'. Expected a publishable key beginning with pk_live_ or pk_test_.")
        }
        if !key.hasPrefix(environment.keyPrefix) {
            throw SubfayError.invalidConfiguration(
                message: "Key/environment mismatch: environment is \(environment.rawValue) but the key does not start with \(environment.keyPrefix).")
        }
    }
}
