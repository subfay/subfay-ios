import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import Subfay

/// A fake Subfay server. Each route answers with a status and a JSON body;
/// every request is recorded.
final class FakeServer: HTTPTransport {
    struct Recorded {
        let method: String
        let path: String
        let query: String?
        let headers: [String: String]
        let body: [String: Any]?
    }

    typealias Handler = (Recorded) -> (Int, Any?, [String: String])

    private let lock = NSLock()
    private var routes: [String: Handler] = [:]
    private(set) var requests: [Recorded] = []
    var offline = false

    func on(_ method: String, _ path: String, _ handler: @escaping Handler) {
        lock.lock(); routes["\(method) \(path)"] = handler; lock.unlock()
    }

    func on(_ method: String, _ path: String, status: Int = 200, data: Any?) {
        on(method, path) { _ in (status, ["success": status < 400, "data": data ?? NSNull()], [:]) }
    }

    func calls(_ method: String, _ path: String) -> [Recorded] {
        lock.lock(); defer { lock.unlock() }
        return requests.filter { $0.method == method && $0.path == path }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if offline { throw URLError(.notConnectedToInternet) }
        let url = request.url!
        var body: [String: Any]?
        if let data = request.httpBody {
            body = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }
        let recorded = Recorded(
            method: request.httpMethod ?? "GET",
            path: url.path,
            query: url.query,
            headers: request.allHTTPHeaderFields ?? [:],
            body: body)
        lock.lock()
        requests.append(recorded)
        let handler = routes["\(recorded.method) \(recorded.path)"]
        lock.unlock()

        let (status, payload, headers) = handler?(recorded)
            ?? (404, ["success": false, "error": "No route for \(recorded.method) \(recorded.path)"], [:])
        let data = try payload.map { try JSONSerialization.data(withJSONObject: $0, options: [.fragmentsAllowed]) } ?? Data()
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        return (data, response)
    }

    /// The usual identify and entitlements answers.
    func standard(customerId: String = "6f1c1e1a-1111-4b8e-9a51-0e6c3bfa0001", entitlements: [[String: Any]] = []) {
        on("POST", "/customers/identify") { request in
            let external = request.body?["externalId"] as? String ?? ""
            return (200, ["success": true, "data": [
                "customerId": customerId,
                "externalId": external,
                "token": "token-\(external)",
                "isNewCustomer": false,
                "expiresAt": "2099-01-01T00:00:00Z"
            ]], [:])
        }
        on("GET", "/customers/me/entitlements", data: entitlements)
    }
}

final class FakeStore: StoreBridge {
    var products: [StoreProduct] = []
    var outcome: StorePurchaseOutcome = .cancelled
    var current: [StoreTransaction] = []
    var unfinished: [StoreTransaction] = []
    private(set) var purchases: [(productId: String, token: UUID?)] = []
    private(set) var finished: [String] = []
    private(set) var synced = 0

    func products(for ids: [String]) async throws -> [StoreProduct] {
        products.filter { ids.contains($0.id) }
    }

    func purchase(productId: String, accountToken: UUID?) async throws -> StorePurchaseOutcome {
        purchases.append((productId, accountToken))
        return outcome
    }

    func currentTransactions() async -> [StoreTransaction] { current }
    func unfinishedTransactions() async -> [StoreTransaction] { unfinished }
    func syncWithAppStore() async throws { synced += 1 }
    func finish(transactionId: String) async { finished.append(transactionId) }
    func transactionUpdates() -> AsyncStream<StoreTransaction> { AsyncStream { _ in } }
}

enum TestKeys {
    static let live = "pk_live_test123"
    static let sandbox = "pk_test_test123"
}
