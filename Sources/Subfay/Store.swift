import Foundation

/// A completed App Store transaction, as Subfay needs it. The server looks it
/// up with Apple by `id`; nothing else on the device is trusted.
public struct StoreTransaction: Equatable {
    public let id: String
    public let originalId: String
    public let productId: String
    /// StoreKit could not verify Apple's signature on the device. The server
    /// still asks Apple; this is only reported.
    public let isLocallyVerified: Bool

    public init(id: String, originalId: String, productId: String, isLocallyVerified: Bool = true) {
        self.id = id
        self.originalId = originalId
        self.productId = productId
        self.isLocallyVerified = isLocallyVerified
    }
}

public enum StorePurchaseOutcome: Equatable {
    case success(StoreTransaction)
    case cancelled
    case pending
}

/// The App Store side of the SDK. `StoreKit2Store` is the real one; tests
/// replace it.
public protocol StoreBridge: AnyObject {
    func products(for ids: [String]) async throws -> [StoreProduct]
    /// Shows the App Store purchase sheet. `accountToken` goes into the
    /// transaction as `appAccountToken`, so Apple's server notifications name
    /// the app user.
    func purchase(productId: String, accountToken: UUID?) async throws -> StorePurchaseOutcome
    /// Transactions the App Store still considers active for this Apple ID,
    /// plus any the SDK has not finished yet.
    func currentTransactions() async -> [StoreTransaction]
    /// Transactions Apple delivered but the SDK has not finished: a purchase
    /// whose validation failed, or one made while the app was closed.
    func unfinishedTransactions() async -> [StoreTransaction]
    /// Asks the App Store to refresh this Apple ID's transactions. May show a
    /// sign-in prompt, so only call it when the user tapped Restore.
    func syncWithAppStore() async throws
    /// Tells the App Store the purchase was delivered.
    func finish(transactionId: String) async
    /// Transactions that complete outside a purchase call: Ask to Buy approvals,
    /// renewals, purchases made on another device or from an offer code.
    func transactionUpdates() -> AsyncStream<StoreTransaction>
}

#if canImport(StoreKit)
import StoreKit

/// StoreKit 2. It also sees purchases made with StoreKit 1 or another SDK, so
/// users moving from such an app keep what they bought.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
public final class StoreKit2Store: StoreBridge {
    private let lock = NSLock()
    /// Transactions waiting for `finish`, by id. StoreKit needs the object.
    private var open: [String: Transaction] = [:]
    private var productCache: [String: Product] = [:]

    public init() {}

    public func products(for ids: [String]) async throws -> [StoreProduct] {
        let wanted = Array(Set(ids.filter { !$0.isEmpty }))
        if wanted.isEmpty { return [] }
        let found: [Product]
        do {
            found = try await Product.products(for: wanted)
        } catch {
            throw SubfayError.storeError(message: error.localizedDescription)
        }
        locked { for product in found { productCache[product.id] = product } }
        return found.map(Self.map)
    }

    public func purchase(productId: String, accountToken: UUID?) async throws -> StorePurchaseOutcome {
        let product = try await product(for: productId)
        var options: Set<Product.PurchaseOption> = []
        if let token = accountToken {
            options.insert(.appAccountToken(token))
        }

        let result: Product.PurchaseResult
        do {
            result = try await product.purchase(options: options)
        } catch StoreKitError.userCancelled {
            return .cancelled
        } catch {
            throw SubfayError.storeError(message: error.localizedDescription)
        }

        switch result {
        case .success(let verification):
            return .success(remember(verification))
        case .userCancelled:
            return .cancelled
        case .pending:
            return .pending
        @unknown default:
            return .pending
        }
    }

    public func currentTransactions() async -> [StoreTransaction] {
        var result: [StoreTransaction] = []
        var seen = Set<String>()
        for await verification in Transaction.currentEntitlements {
            let tx = remember(verification)
            if seen.insert(tx.id).inserted { result.append(tx) }
        }
        for await verification in Transaction.unfinished {
            let tx = remember(verification)
            if seen.insert(tx.id).inserted { result.append(tx) }
        }
        return result
    }

    public func unfinishedTransactions() async -> [StoreTransaction] {
        var result: [StoreTransaction] = []
        for await verification in Transaction.unfinished {
            result.append(remember(verification))
        }
        return result
    }

    public func syncWithAppStore() async throws {
        do {
            try await AppStore.sync()
        } catch StoreKitError.userCancelled {
            // The user closed the sign-in prompt; restore what is on the device.
        } catch {
            throw SubfayError.storeError(message: error.localizedDescription)
        }
    }

    public func finish(transactionId: String) async {
        let tx = locked { open.removeValue(forKey: transactionId) }
        await tx?.finish()
    }

    public func transactionUpdates() -> AsyncStream<StoreTransaction> {
        AsyncStream { continuation in
            let task = Task { [weak self] in
                for await verification in Transaction.updates {
                    guard let self = self else { break }
                    continuation.yield(self.remember(verification))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func product(for id: String) async throws -> Product {
        if let cached = locked({ productCache[id] }) { return cached }
        _ = try await products(for: [id])
        guard let product = locked({ productCache[id] }) else {
            throw SubfayError.storeError(
                message: "The App Store has no product '\(id)'. Check the product id and that it is ready for sale in App Store Connect.")
        }
        return product
    }

    /// Synchronous so the lock is never held across an await.
    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    private func remember(_ verification: VerificationResult<Transaction>) -> StoreTransaction {
        // An unverified transaction is still sent to the server, which asks
        // Apple itself; the device's opinion decides nothing.
        let transaction: Transaction
        let verified: Bool
        switch verification {
        case .verified(let tx):
            transaction = tx
            verified = true
        case .unverified(let tx, _):
            transaction = tx
            verified = false
        }
        let id = String(transaction.id)
        locked { open[id] = transaction }
        return StoreTransaction(
            id: id,
            originalId: String(transaction.originalID),
            productId: transaction.productID,
            isLocallyVerified: verified)
    }

    private static func map(_ product: Product) -> StoreProduct {
        let kind: StoreProduct.Kind
        switch product.type {
        case .autoRenewable: kind = .autoRenewable
        case .nonRenewable: kind = .nonRenewable
        case .consumable: kind = .consumable
        case .nonConsumable: kind = .nonConsumable
        default: kind = .unknown
        }
        var currency: String?
        if #available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *) {
            currency = product.priceFormatStyle.currencyCode
        }
        return StoreProduct(
            id: product.id,
            displayName: product.displayName,
            description: product.description,
            displayPrice: product.displayPrice,
            price: product.price,
            currencyCode: currency,
            kind: kind)
    }
}
#endif
