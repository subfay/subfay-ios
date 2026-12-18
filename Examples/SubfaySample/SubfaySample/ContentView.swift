import SwiftUI

/// The list of flows. Each opens its own screen; all but Configure wait until the SDK is configured.
struct ContentView: View {
    @State private var configured = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Run each Subfay flow on its own. Start with Configure.")
                        .foregroundStyle(.secondary)
                }
                Section {
                    row("1. Configure", "Publishable key and environment", locked: false) {
                        ConfigureFlow(configured: $configured)
                    }
                    row("2. Identify", "Your user id ↔ Subfay customer") { IdentifyFlow() }
                    row("3. Entitlements", "What this user can access") { EntitlementsFlow() }
                    row("4. Paywall", "Current offering from the dashboard", available: false) {
                        NotYetFlow(
                            title: "4. Paywall",
                            whatItWillDo: "Loads the current offering and draws the paywall designed in the dashboard, "
                                + "with App Store prices.",
                            sdkCalls: ["getCurrentOffering()", "SubfayPaywallView"]
                        )
                    }
                    row("5. Purchase", "Buy a product, server validates", available: false) {
                        NotYetFlow(
                            title: "5. Purchase",
                            whatItWillDo: "Buys with StoreKit 2 using the Subfay customer id as appAccountToken, sends "
                                + "the transaction to Subfay, which checks it with Apple, and finishes it only if it "
                                + "is valid.",
                            sdkCalls: ["purchase(product)", "validatePurchase(transaction)"]
                        )
                    }
                    row("6. Restore", "Send App Store purchases to Subfay", available: false) {
                        NotYetFlow(
                            title: "6. Restore",
                            whatItWillDo: "Reads Transaction.currentEntitlements and sends them to Subfay. The App "
                                + "Store requires a Restore button.",
                            sdkCalls: ["restorePurchases()"]
                        )
                    }
                    row("7. Balances", "Consumable balances and consume", available: false) {
                        NotYetFlow(
                            title: "7. Balances",
                            whatItWillDo: "Shows consumable balances (coins, credits) and spends them with an "
                                + "idempotency key, so a retry does not spend twice.",
                            sdkCalls: ["getBalances()", "consume(productId:amount:idempotencyKey:)"]
                        )
                    }
                }
            }
            .navigationTitle("Subfay Sample")
        }
    }

    private func row<Destination: View>(
        _ title: String,
        _ subtitle: String,
        locked: Bool = true,
        available: Bool = true,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink(destination: destination()) {
            VStack(alignment: .leading) {
                Text(title)
                Text(available ? subtitle : "\(subtitle) · not in the SDK yet")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .disabled(locked && !configured)
    }
}
