import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Sends one HTTP request. The default uses `URLSession`; tests pass a fake.
public protocol HTTPTransport: AnyObject {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

final class URLSessionTransport: HTTPTransport {
    private let session: URLSession

    init(timeout: TimeInterval) {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = timeout
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: config)
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response): (Data, URLResponse) = try await withCheckedThrowingContinuation { continuation in
            // dataTask works on every OS version the package supports, including
            // Linux, where the async URLSession API is missing.
            let task = session.dataTask(with: request) { data, response, error in
                if let error = error {
                    continuation.resume(throwing: error)
                } else if let response = response {
                    continuation.resume(returning: (data ?? Data(), response))
                } else {
                    continuation.resume(throwing: URLError(.badServerResponse))
                }
            }
            task.resume()
        }
        guard let http = response as? HTTPURLResponse else {
            throw SubfayError.networkError(message: "Invalid response")
        }
        return (data, http)
    }
}

/// The HTTP layer. Every request carries the publishable key (the server reads
/// sandbox or production from it) and the device id the customer token is
/// bound to; customer calls also carry the token.
final class APIClient {
    private let transport: HTTPTransport
    private let baseURL: String
    private let apiKey: String
    private let lock = NSLock()
    private var _token: String?
    private var _deviceId: String?

    var token: String? {
        get { lock.lock(); defer { lock.unlock() }; return _token }
        set { lock.lock(); _token = newValue; lock.unlock() }
    }

    var deviceId: String? {
        get { lock.lock(); defer { lock.unlock() }; return _deviceId }
        set { lock.lock(); _deviceId = newValue; lock.unlock() }
    }

    init(apiKey: String, baseURL: String, transport: HTTPTransport) {
        self.apiKey = apiKey
        self.baseURL = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        self.transport = transport
    }

    func get<T: Decodable>(_ path: String, customer: Bool) async throws -> T? {
        try await send("GET", path, body: Optional<Empty>.none, customer: customer)
    }

    func post<T: Decodable, B: Encodable>(_ path: String, body: B?, customer: Bool) async throws -> T? {
        try await send("POST", path, body: body, customer: customer)
    }

    func patch<T: Decodable, B: Encodable>(_ path: String, body: B?, customer: Bool) async throws -> T? {
        try await send("PATCH", path, body: body, customer: customer)
    }

    struct Empty: Codable {}

    func send<T: Decodable, B: Encodable>(_ method: String, _ path: String, body: B?, customer: Bool) async throws -> T? {
        let token = self.token
        if customer && (token ?? "").isEmpty {
            throw SubfayError.notIdentified
        }
        guard let url = URL(string: baseURL + path) else {
            throw SubfayError.invalidConfiguration(message: "Invalid URL: \(baseURL + path)")
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(apiKey, forHTTPHeaderField: "X-API-Key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Subfay-iOS/\(Subfay.version)", forHTTPHeaderField: "User-Agent")
        if let deviceId = deviceId, !deviceId.isEmpty {
            request.setValue(deviceId, forHTTPHeaderField: "X-Device-Id")
        }
        if customer, let token = token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body = body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder.subfay.encode(body)
        }

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch let error as SubfayError {
            throw error
        } catch let error as URLError where error.code == .timedOut {
            throw SubfayError.timeout
        } catch {
            throw SubfayError.networkError(message: error.localizedDescription)
        }

        let envelope = try? JSONDecoder.subfay.decode(Envelope.self, from: data)
        guard (200...299).contains(response.statusCode) else {
            throw Self.error(for: response, envelope: envelope, data: data)
        }
        if data.isEmpty { return nil }

        do {
            // Most endpoints answer { success, data }; a few send the payload bare.
            if let json = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? [String: Any],
               json["success"] != nil || json["data"] != nil {
                guard let payload = json["data"], !(payload is NSNull) else { return nil }
                let payloadData = try JSONSerialization.data(withJSONObject: payload, options: [.fragmentsAllowed])
                return try JSONDecoder.subfay.decode(T.self, from: payloadData)
            }
            return try JSONDecoder.subfay.decode(T.self, from: data)
        } catch {
            throw SubfayError.serverError(statusCode: response.statusCode, message: "Unexpected response: \(error)")
        }
    }

    static func error(for response: HTTPURLResponse, envelope: Envelope?, data: Data) -> SubfayError {
        let status = response.statusCode
        let message = envelope?.error ?? envelope?.message ?? "Request failed with status \(status)."
        let code = envelope?.errorCode
        switch status {
        case 400:
            if code == "INSUFFICIENT_BALANCE" || message.range(of: "insufficient balance", options: .caseInsensitive) != nil {
                return .insufficientBalance(message: message)
            }
            return .validationError(message: message, code: code)
        case 401: return .authenticationError(message: message)
        case 403: return .forbidden(message: message, code: code)
        case 404: return .notFound(message: message)
        case 409: return .conflict(message: message)
        case 429:
            let retry = (response.value(forHTTPHeaderField: "Retry-After")).flatMap { Int($0) }
            return .rateLimited(retryAfter: retry)
        default: return .serverError(statusCode: status, message: message)
        }
    }

    struct Envelope: Decodable {
        let success: Bool?
        let error: String?
        let message: String?
        let errorCode: String?
    }
}
