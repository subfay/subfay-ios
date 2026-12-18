# Subfay iOS sample app

A small SwiftUI app that runs each Subfay flow on its own screen, so you can
try the SDK step by step and copy the code you need.

> This sample was written without Xcode and has not been built or run on a
> device yet. If something does not compile, please open an issue.

## Flows

| Screen | What it shows | Status |
| --- | --- | --- |
| Configure | `Subfay.configure(apiKey:environment:options:)` with a publishable key | Works |
| Identify | `identify(externalUserId:)`, `getCurrentCustomer()`, `logout()` | Works (identify is local in this SDK version) |
| Entitlements | `getEntitlements()`, `hasEntitlement(_:)`, `syncEntitlements()`, `entitlementsPublisher`, `requiresEntitlement` | Works |
| Paywall / offerings | Show the offering set up in the dashboard | Not yet available in this SDK |
| Purchase | StoreKit 2 purchase, then server-side check | Not yet available in this SDK |
| Restore | Restore past purchases | Not yet available in this SDK |
| Check a transaction | Send a transaction to Subfay for checking | Not yet available in this SDK |

The "not yet available" screens are already in the list, so they can be filled
in as soon as the SDK adds these calls.

## Run it

1. Open `Examples/SubfaySample/SubfaySample.xcodeproj` in Xcode 15 or newer.
   The project uses the Subfay package from this repository (`../..`).
2. Put your **publishable** key (`pk_...`) in `SubfaySample/SampleConfig.swift`.
   Never put a secret key (`sk_...`) in an app.
3. Pick a simulator or device and press Run. The app targets iOS 16.

## Dashboard setup

- Create your app, products and entitlements in the Subfay dashboard.
- In App Store Connect, set the server notification URL to the one Subfay gives
  you and choose **App Store Server Notifications Version 2**. Version 1 is not
  supported.
- Test purchases with a Sandbox tester account, never with real money.

## Who decides access

Subfay's server checks every purchase with Apple and decides which entitlements
a customer has. The app only asks the server and shows the answer. Do not
unlock content from what the device says alone.

## Known gap

In this SDK version entitlements are read from `{baseURL}/entitlements/{id}`,
while the Subfay API serves them under `/iap/entitlements/{id}`. Until the SDK
is updated, the Entitlements screen may get an error from the live API.
