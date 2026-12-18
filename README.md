# Subfay iOS SDK

Subscriptions and in-app purchases for iOS, macOS, tvOS and watchOS apps.

The SDK runs the purchase with StoreKit 2, sends it to Subfay, and Subfay's
server checks it with Apple before anything is unlocked. Your app passes the
API key and the user's id; it never decides what a purchase is worth.

## Requirements

- iOS 15+ / macOS 12+ / tvOS 15+ / watchOS 8+ (StoreKit 2)
- Swift 5.9+, Xcode 15+
- In App Store Connect, App Store Server Notifications **Version 2** pointed at
  the URL shown in the Subfay dashboard.

## Installation

Swift Package Manager:

```swift
dependencies: [
    .package(url: "https://github.com/subfay/subfay-ios.git", from: "2.0.0")
]
```

Or in Xcode: File → Add Package Dependencies, then the repository URL.

## Quick start

```swift
import Subfay

@main
struct MyApp: App {
    init() {
        // The publishable key from the dashboard. Never put the sk_ key in an app.
        try? Subfay.configure(apiKey: "pk_live_…")
    }
    var body: some Scene { WindowGroup { ContentView() } }
}
```

After sign-in, tell Subfay who the user is. Use your own stable user id;
purchases are recorded under it.

```swift
try await Subfay.identify(appUserId: user.id)
```

Check access:

```swift
if try await Subfay.hasEntitlement("pro") { … }

// or react to changes
Subfay.entitlementsPublisher.sink { keys in … }
```

Refresh when the app comes back to the foreground:

```swift
.onChange(of: scenePhase) { phase in
    if phase == .active { Task { await Subfay.refreshIfStale() } }
}
```

## Paywall

Show the paywall designed in the dashboard. Prices come from the App Store in
the user's currency, and the Terms of Use and Privacy Policy links are always
shown.

```swift
.sheet(isPresented: $showPaywall) {
    SubfayPaywallView { result in
        if case .purchased = result { showPaywall = false }
    }
}
```

To build your own screen with the same behaviour, use `PaywallState`:

```swift
var paywall = try await Subfay.getPaywall()
for plan in paywall.plans {
    print(plan.displayName, paywall.price(for: plan) ?? "—", paywall.status(for: plan).label)
}
```

## Purchases

```swift
switch try await Subfay.purchase(plan: plan) {
case .purchased:        // the server confirmed it; entitlements are already updated
case .cancelled:        // the user closed the sheet
case .pending:          // Ask to Buy or SCA; it completes later by itself
case .rejected(let r):  // the server refused it: r.errorMessage
}
```

A purchase is finished with Apple only after Subfay's server accepts it. If
the network drops in between, the SDK tries again on the next launch.

Restore, for a "Restore purchases" button:

```swift
let result = try await Subfay.restorePurchases()
```

## Consumables

```swift
let coins = try await Subfay.getBalance(productId: "coins")
let left = try await Subfay.consume(productId: "coins", amount: 10, idempotencyKey: "unlock-level-12")
```

## Sandbox

Use the `pk_test_` key with `.sandbox`:

```swift
try Subfay.configure(apiKey: "pk_test_…", environment: .sandbox)
```

## Sample app

`Examples/SubfaySample` is a SwiftUI app that runs each Subfay flow on its own screen. See [its README](Examples/SubfaySample/README.md).

## Upgrading from 1.0

- `configure` now throws: it refuses secret keys and a key for the other environment.
- `identify(externalUserId:)` is now `identify(appUserId:)` and talks to the server.
- The minimum iOS version is 15.

See [CHANGELOG.md](CHANGELOG.md).

## License

MIT
