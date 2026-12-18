import Foundation

/// Key/value persistence for the SDK's session.
public protocol SubfayStorage: AnyObject {
    func string(forKey key: String) -> String?
    func set(_ value: String, forKey key: String)
    func remove(forKey key: String)
}

/// The default store, in `UserDefaults`.
public final class UserDefaultsStorage: SubfayStorage {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func string(forKey key: String) -> String? { defaults.string(forKey: key) }
    public func set(_ value: String, forKey key: String) { defaults.set(value, forKey: key) }
    public func remove(forKey key: String) { defaults.removeObject(forKey: key) }
}

/// Keeps state in memory only; the user is identified again on every launch.
/// Useful for tests.
public final class MemoryStorage: SubfayStorage {
    private var values: [String: String] = [:]
    private let lock = NSLock()

    public init() {}

    public func string(forKey key: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return values[key]
    }

    public func set(_ value: String, forKey key: String) {
        lock.lock(); defer { lock.unlock() }
        values[key] = value
    }

    public func remove(forKey key: String) {
        lock.lock(); defer { lock.unlock() }
        values[key] = nil
    }
}
