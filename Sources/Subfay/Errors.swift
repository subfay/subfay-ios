import Foundation

/// Every error the SDK throws.
///
/// The 1.0 cases are kept so code that matched on them still compiles; the
/// later cases are new in 2.0.
public enum SubfayError: LocalizedError, Equatable {
    /// No connection, DNS failure or a dropped response.
    case networkError(message: String)
    /// The API key or the customer token was rejected (401).
    case authenticationError(message: String)
    /// The key is missing, malformed, a secret key, or for the other environment.
    case invalidConfiguration(message: String)
    /// A 5xx, or an answer the SDK could not read.
    case serverError(statusCode: Int, message: String)
    case cacheError(message: String)
    case unknown(message: String)

    /// The request was refused (403), e.g. a device the customer is not allowed on.
    case forbidden(message: String, code: String?)
    /// The thing asked for does not exist (404).
    case notFound(message: String)
    /// The API rejected the request's content (400).
    case validationError(message: String, code: String?)
    /// The request clashed with an earlier one, e.g. a reused idempotency key (409).
    case conflict(message: String)
    /// Too many requests (429). `retryAfter` is in seconds when the server said.
    case rateLimited(retryAfter: Int?)
    /// A consume asked for more than the balance holds.
    case insufficientBalance(message: String)
    /// The request did not finish within the configured timeout.
    case timeout
    /// A method was called before `Subfay.configure`.
    case notConfigured
    /// A method that needs a customer was called before `Subfay.identify`.
    case notIdentified
    /// The App Store could not run the purchase (product missing, payments
    /// disabled, StoreKit error). `message` is StoreKit's description.
    case storeError(message: String)
    /// A purchase for this product is already running.
    case purchaseInProgress

    public var errorDescription: String? {
        switch self {
        case .networkError(let message): return "Network error: \(message)"
        case .authenticationError(let message): return "Authentication error: \(message)"
        case .invalidConfiguration(let message): return "Configuration error: \(message)"
        case .serverError(let statusCode, let message): return "Server error (\(statusCode)): \(message)"
        case .cacheError(let message): return "Cache error: \(message)"
        case .unknown(let message): return "Unknown error: \(message)"
        case .forbidden(let message, _): return "Forbidden: \(message)"
        case .notFound(let message): return "Not found: \(message)"
        case .validationError(let message, _): return "Rejected: \(message)"
        case .conflict(let message): return "Conflict: \(message)"
        case .rateLimited(let retryAfter):
            return retryAfter.map { "Too many requests; retry in \($0)s." } ?? "Too many requests."
        case .insufficientBalance(let message): return "Insufficient balance: \(message)"
        case .timeout: return "The request timed out."
        case .notConfigured: return "SDK not configured. Call Subfay.configure() first."
        case .notIdentified: return "No customer identified. Call Subfay.identify() first."
        case .storeError(let message): return "App Store error: \(message)"
        case .purchaseInProgress: return "A purchase for this product is already in progress."
        }
    }

    /// True for failures that may go away on their own (offline, timeout, 5xx, 429).
    var isTransient: Bool {
        switch self {
        case .networkError, .timeout, .serverError, .rateLimited: return true
        default: return false
        }
    }
}
