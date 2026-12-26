import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import Subfay

private let customerId = "3F2504E0-4F89-41D3-9A0C-0305E82C3301"

final class SubfayTests: XCTestCase {
    override func setUp() {
        let options = ConfigOptions(baseURL: "https://subfay.test")
        Subfay.configure(apiKey: "pk_test_x", environment: .sandbox, options: options)
        let session = URLSessionConfiguration.ephemeral
        session.protocolClasses = [FakeBackend.self]
        Subfay.shared.apiClient = APIClient(
            configuration: Configuration(apiKey: "pk_test_x", environment: .sandbox, options: options),
            sessionConfiguration: session
        )
        Subfay.logout()
        FakeBackend.requests = []
    }

    func testIdentifyUsesTheBackendCustomerId() async throws {
        let customer = try await Subfay.identify(externalUserId: "user_1")

        XCTAssertEqual(customer.id, customerId)
        XCTAssertEqual(try Subfay.getStoreAccountToken(), UUID(uuidString: customerId))
        let entitlements = try await Subfay.getEntitlements()
        XCTAssertEqual(entitlements, ["pro"])

        let identify = FakeBackend.requests[0]
        XCTAssertEqual(identify.httpMethod, "POST")
        XCTAssertEqual(identify.value(forHTTPHeaderField: "X-API-Key"), "pk_test_x")
        let deviceId = identify.value(forHTTPHeaderField: "X-Device-Id")
        XCTAssertNotNil(deviceId)
        XCTAssertEqual(FakeBackend.requests[1].value(forHTTPHeaderField: "X-Device-Id"), deviceId)
    }

    func testIdentifiesAgainWhenTheTokenIsRejected() async throws {
        try await Subfay.identify(externalUserId: "user_1")
        UserDefaults.standard.set("expired", forKey: "subfay_token")

        let entitlements = try await Subfay.syncEntitlements()

        XCTAssertEqual(entitlements, ["pro"])
        XCTAssertEqual(FakeBackend.requests.filter { $0.url?.path == "/customers/identify" }.count, 2)
    }

    func testTokenNeedsAnIdentifiedCustomer() async throws {
        XCTAssertThrowsError(try Subfay.getStoreAccountToken())

        try await Subfay.identify(externalUserId: "user_1")
        Subfay.logout()
        XCTAssertThrowsError(try Subfay.getStoreAccountToken())
    }

    func testNeverReturnsTheMadeUpIdCachedByOlderVersions() async throws {
        let old = Customer(id: UUID().uuidString, externalId: "user_1", email: nil, displayName: nil)
        UserDefaults.standard.set(try JSONEncoder().encode(old), forKey: "subfay_customer")
        XCTAssertThrowsError(try Subfay.getStoreAccountToken())

        try await Subfay.syncEntitlements()
        XCTAssertEqual(try Subfay.getStoreAccountToken(), UUID(uuidString: customerId))
    }
}

/// Stands in for the network, so the tests run the SDK's real request code.
private final class FakeBackend: URLProtocol {
    static var requests: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.requests.append(request)

        var status = 200
        var data = ""
        if request.url?.path == "/customers/identify" {
            data = #"{"customerId":"\#(customerId)","externalId":"user_1","token":"tok"}"#
        } else if request.value(forHTTPHeaderField: "Authorization") == "Bearer tok" {
            data = #"[{"key":"pro","isActive":true},{"key":"pro","isActive":true},{"key":"old","isActive":false}]"#
        } else {
            status = 401
            data = "null"
        }

        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"success":true,"data":\#(data)}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
