# Changelog

## 2.0.0

The SDK now runs App Store purchases itself and Subfay's server decides what
each purchase unlocks. Your app only passes the API key and the user's id.

### Added
- `Subfay.purchase(plan:)` and `purchase(productId:)` with StoreKit 2. The
  transaction is sent to Subfay's server, which checks it with Apple; it is
  finished only after the server accepts it, so a failed check is retried on
  the next launch.
- `Subfay.restorePurchases()`.
- A transaction listener started by `configure`, for Ask to Buy approvals,
  renewals, offer codes and purchases interrupted by a crash.
- `appAccountToken` on every purchase, so Apple's server notifications name
  the right user: your user id when it is a UUID, otherwise Subfay's customer id.
- `Subfay.getCurrentOffering()`, `storeProducts(for:)` and `getPaywall()`.
- `SubfayPaywallView` (SwiftUI) for the dashboard paywall: the single,
  comparison and features templates, App Store prices, Terms of Use and
  Privacy Policy links, Restore and Close buttons. `PaywallState` holds the
  same logic for your own screen.
- Consumable balances: `getBalances()`, `getBalance(productId:)`, `consume(...)`.
- `getCustomerProfile()`, `updateCustomer(_:)`, `entitlementsPublisher`.

### Changed
- `identify(appUserId:)` now creates or finds the customer on the server and
  keeps a 24-hour customer token, renewed automatically. 1.0 only stored a
  customer on the device.
- Entitlements are read from `/customers/me/entitlements`. 1.0 called
  `/entitlements/{id}`, which does not exist on the server.
- Every request sends a persistent `X-Device-Id`.
- Secret `sk_` keys are refused, and the key must match the environment
  (`pk_live_` for production, `pk_test_` for sandbox).
- Offline, the last entitlements are kept and `isStale` is set instead of
  throwing.
- Minimum versions are iOS 15, macOS 12, tvOS 15 and watchOS 8, required by
  StoreKit 2.

### Deprecated
- `identify(externalUserId:)` (use `identify(appUserId:)`),
  `ConfigOptions(cacheExpiration:automaticSync:...)`.
