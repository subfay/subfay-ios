import Combine
import Subfay
import SwiftUI

// Each flow is one view. Copy the Subfay calls inside the ActionButtons.

struct ConfigureFlow: View {
    @EnvironmentObject private var log: FlowLog
    @Binding var configured: Bool
    @State private var key = SampleConfig.apiKey
    @State private var sandbox = SampleConfig.useSandbox
    @State private var baseURL = SampleConfig.baseURL

    var body: some View {
        FlowScreen(
            title: "1. Configure",
            explanation: "Call once at startup with your publishable key (pk_test_ for Sandbox, pk_live_ for Production). "
                + "Never put an sk_ key in an app: secret keys belong on your server."
        ) {
            TextField("Publishable key", text: $key)
            Toggle("Sandbox", isOn: $sandbox)
            TextField("Base URL (empty = Subfay API)", text: $baseURL).keyboardType(.URL)
            ActionButton("Configure") {
                let apiKey = key.trimmingCharacters(in: .whitespaces)
                guard apiKey.hasPrefix("pk_") else {
                    log.write(.error, "Use a publishable key (pk_…). An sk_ key in an app can be read by anyone.")
                    return
                }
                let url = baseURL.trimmingCharacters(in: .whitespaces)
                let done = await log.run("configure(\(sandbox ? "sandbox" : "production"))") {
                    try Subfay.configure(
                        apiKey: apiKey,
                        environment: sandbox ? .sandbox : .production,
                        options: ConfigOptions(logLevel: .debug, baseURL: url.isEmpty ? nil : url)
                    )
                    return "configured"
                }
                if done != nil { configured = true }
            }
        }
    }
}

struct IdentifyFlow: View {
    @EnvironmentObject private var log: FlowLog
    @State private var userId = ""

    var body: some View {
        FlowScreen(
            title: "2. Identify",
            explanation: "Pass your own user id after sign-in. The same id on another device or platform is the same "
                + "customer. Identify also loads the user's entitlements."
        ) {
            TextField("Your user id, e.g. user-42", text: $userId)
            ActionButton("Identify") {
                let id = userId.trimmingCharacters(in: .whitespaces)
                await log.run("identify(\"\(id)\")") { try await Subfay.identify(externalUserId: id) }
            }
            ActionButton("Current customer") {
                await log.run("getCurrentCustomer()") { Subfay.getCurrentCustomer() as Customer? }
            }
            ActionButton("Log out") {
                await log.run("logout()") { Subfay.logout() }
            }
        }
    }
}

struct EntitlementsFlow: View {
    @EnvironmentObject private var log: FlowLog
    @State private var key = "premium"
    @State private var live: [String]?

    var body: some View {
        FlowScreen(
            title: "3. Entitlements",
            explanation: "Subfay's server decides what the user can access after checking each purchase with Apple or "
                + "Google. The app only reads the answer; it never grants access itself."
        ) {
            Text("From entitlementsPublisher: " + (live.map { $0.isEmpty ? "none" : $0.joined(separator: ", ") } ?? "no update yet"))
            TextField("Entitlement key", text: $key)
            ActionButton("Has entitlement?") {
                let k = key.trimmingCharacters(in: .whitespaces)
                await log.run("hasEntitlement(\"\(k)\")") { try await Subfay.hasEntitlement(k) }
            }
            ActionButton("All entitlements (cached)") {
                await log.run("getEntitlements()") { try await Subfay.getEntitlements() }
            }
            ActionButton("Sync from server") {
                await log.run("syncEntitlements()") { try await Subfay.syncEntitlements() }
            }
            if live?.contains(key.trimmingCharacters(in: .whitespaces)) == true {
                Label("Premium content unlocked", systemImage: "lock.open")
            } else {
                Label("Premium content locked", systemImage: "lock")
            }
        }
        .onReceive(Subfay.entitlementsPublisher.receive(on: DispatchQueue.main)) { live = $0 }
    }
}

/// A flow the iOS SDK does not have yet. When the SDK adds it, replace this view
/// with a real one in this file and flip `available` in ContentView.
struct NotYetFlow: View {
    let title: String
    let whatItWillDo: String
    let sdkCalls: [String]

    var body: some View {
        FlowScreen(title: title, explanation: whatItWillDo) {
            Text("Not yet available in the Subfay iOS SDK. This screen is ready for it and will run the flow once "
                + "the SDK adds these calls.")
            Text("Coming: " + sdkCalls.joined(separator: ", "))
                .font(.system(.caption, design: .monospaced))
        }
    }
}
