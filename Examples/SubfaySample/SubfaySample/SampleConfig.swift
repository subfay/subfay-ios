import Foundation

/// What the Configure screen starts with. Put your publishable key here, or type it on the screen.
/// Only pk_ keys: an sk_ key must never ship in an app.
enum SampleConfig {
    /// Dashboard → your app → API keys. pk_test_ = Sandbox, pk_live_ = Production.
    static let apiKey = "pk_test_your_key_here"
    static let useSandbox = true
    /// Leave empty for Subfay's API; set it to point at your own Subfay server.
    static let baseURL = ""
}
