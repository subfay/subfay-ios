#if canImport(SwiftUI)
import SwiftUI

/// Draws the paywall designed in the Subfay dashboard and runs the purchase.
///
/// Prices come from the App Store on the device, in the user's currency. The
/// Terms of Use and Privacy Policy links from the dashboard are always shown,
/// as Apple's review requires for subscriptions. A plan whose price the App
/// Store did not return cannot be bought.
///
/// ```swift
/// .sheet(isPresented: $showPaywall) {
///     SubfayPaywallView { result in
///         if case .purchased = result { showPaywall = false }
///     }
/// }
/// ```
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
public struct SubfayPaywallView: View {
    public typealias PurchaseHandler = (PurchaseResult) -> Void

    private let preloaded: PaywallState?
    private let fallback: AnyView?
    private let onPurchase: PurchaseHandler?
    private let onRestore: ((RestoreResult) -> Void)?
    private let onClose: (() -> Void)?

    @SwiftUI.Environment(\.dismiss) private var dismiss
    @State private var state: PaywallState?
    @State private var loading = false
    @State private var busy = false
    @State private var message: String?

    /// Loads the current offering and its App Store prices itself.
    /// - Parameters:
    ///   - fallback: Shown when the offering has no paywall this SDK can draw
    ///     (none designed, or a newer design version). Defaults to a short note.
    ///   - onPurchase: Called with every purchase outcome except cancel.
    ///   - onRestore: Called after Restore Purchases finishes.
    ///   - onClose: Called by the close button; defaults to dismissing the view.
    public init(
        fallback: AnyView? = nil,
        onPurchase: PurchaseHandler? = nil,
        onRestore: ((RestoreResult) -> Void)? = nil,
        onClose: (() -> Void)? = nil
    ) {
        preloaded = nil
        self.fallback = fallback
        self.onPurchase = onPurchase
        self.onRestore = onRestore
        self.onClose = onClose
    }

    /// Draws a state you loaded with `Subfay.getPaywall()`.
    public init(
        state: PaywallState,
        fallback: AnyView? = nil,
        onPurchase: PurchaseHandler? = nil,
        onRestore: ((RestoreResult) -> Void)? = nil,
        onClose: (() -> Void)? = nil
    ) {
        preloaded = state
        self.fallback = fallback
        self.onPurchase = onPurchase
        self.onRestore = onRestore
        self.onClose = onClose
        _state = State(initialValue: state)
    }

    public var body: some View {
        Group {
            if let state = state, let config = state.config, !state.plans.isEmpty {
                paywall(state, config)
            } else if loading || (state == nil && message == nil) {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if state != nil, let fallback = fallback {
                fallback
            } else {
                VStack(spacing: 12) {
                    Text(message ?? "Subscriptions are not available right now.")
                        .multilineTextAlignment(.center)
                    Button("Try again") { Task { await load() } }
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            if preloaded == nil && state == nil { await load() }
        }
    }

    // MARK: Layout

    @ViewBuilder
    private func paywall(_ state: PaywallState, _ config: PaywallConfig) -> some View {
        let theme = config.theme
        let content = config.content
        ZStack(alignment: .topTrailing) {
            Color(subfayHex: theme.backgroundColor).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header(content, theme)
                    switch config.template {
                    case PaywallTemplate.single:
                        if let plan = state.highlightPlan { planCard(plan, state, theme, selectable: false) }
                        features(content, theme)
                    case PaywallTemplate.features:
                        features(content, theme)
                        plans(state, theme)
                    default:
                        plans(state, theme)
                        features(content, theme)
                    }
                    if let message = message {
                        Text(message).font(.footnote).foregroundColor(.red)
                    }
                    purchaseButton(state, theme)
                    footer(state, content, theme)
                }
                .padding(20)
                .padding(.top, content.showCloseButton ? 24 : 0)
            }
            if content.showCloseButton {
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .foregroundColor(Color(subfayHex: theme.mutedTextColor))
                        .padding(12)
                }
                .accessibilityLabel("Close")
            }
        }
        .font(theme.font == "rounded" ? .system(.body, design: .rounded) : .body)
        .disabled(busy)
        .overlay { if busy { ProgressView() } }
    }

    @ViewBuilder
    private func header(_ content: PaywallContent, _ theme: PaywallTheme) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let url = PaywallState.httpURL(content.heroImageUrl) ?? PaywallState.httpURL(content.logoUrl) {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFit()
                } placeholder: {
                    Color.clear
                }
                .frame(maxWidth: .infinity, maxHeight: 180)
            }
            if !content.title.isEmpty {
                Text(content.title).font(.title.bold()).foregroundColor(Color(subfayHex: theme.textColor))
            }
            if !content.subtitle.isEmpty {
                Text(content.subtitle).foregroundColor(Color(subfayHex: theme.mutedTextColor))
            }
        }
    }

    @ViewBuilder
    private func features(_ content: PaywallContent, _ theme: PaywallTheme) -> some View {
        if !content.features.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(content.features.enumerated()), id: \.offset) { _, feature in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(feature.icon.isEmpty ? "\u{2713}" : feature.icon)
                            .foregroundColor(Color(subfayHex: theme.primaryColor))
                        Text(feature.text).foregroundColor(Color(subfayHex: theme.textColor))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func plans(_ state: PaywallState, _ theme: PaywallTheme) -> some View {
        VStack(spacing: 12) {
            ForEach(state.plans) { plan in
                planCard(plan, state, theme, selectable: true)
            }
        }
    }

    @ViewBuilder
    private func planCard(_ plan: OfferingPlan, _ state: PaywallState, _ theme: PaywallTheme, selectable: Bool) -> some View {
        let selected = !selectable || state.isSelected(plan)
        let status = state.status(for: plan)
        let primary = Color(subfayHex: theme.primaryColor)
        let radius = CGFloat(theme.cornerRadius)
        Button {
            if selectable { self.state?.select(plan) }
        } label: {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(plan.displayName).font(.headline).foregroundColor(Color(subfayHex: theme.textColor))
                        if let badge = state.badge(for: plan) {
                            Text(badge)
                                .font(.caption2.bold())
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(primary)
                                .foregroundColor(.white)
                                .clipShape(Capsule())
                        }
                    }
                    if let subtitle = state.subtitle(for: plan) {
                        Text(subtitle).font(.subheadline).foregroundColor(Color(subfayHex: theme.mutedTextColor))
                    }
                    if status != .none {
                        Text(status.label).font(.caption).foregroundColor(primary)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    if let original = plan.originalDisplayPrice, !original.isEmpty {
                        Text(original).font(.caption).strikethrough()
                            .foregroundColor(Color(subfayHex: theme.mutedTextColor))
                    }
                    Text(state.price(for: plan) ?? "\u{2014}")
                        .font(.headline)
                        .foregroundColor(Color(subfayHex: theme.textColor))
                }
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: radius)
                    .stroke(selected ? primary : Color(subfayHex: theme.mutedTextColor).opacity(0.3), lineWidth: selected ? 2 : 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(selectable && !state.canSelect(plan))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private func purchaseButton(_ state: PaywallState, _ theme: PaywallTheme) -> some View {
        let priceText = state.selectedPlan.flatMap { state.price(for: $0) }
        Button {
            Task { await buy() }
        } label: {
            VStack(spacing: 2) {
                Text(state.ctaLabel).font(.headline)
                if let priceText = priceText { Text(priceText).font(.caption) }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Color(subfayHex: theme.primaryColor).opacity(state.canPurchase ? 1 : 0.4))
            .foregroundColor(.white)
            .clipShape(RoundedRectangle(cornerRadius: CGFloat(theme.cornerRadius)))
        }
        .buttonStyle(.plain)
        .disabled(!state.canPurchase)
    }

    @ViewBuilder
    private func footer(_ state: PaywallState, _ content: PaywallContent, _ theme: PaywallTheme) -> some View {
        let muted = Color(subfayHex: theme.mutedTextColor)
        VStack(spacing: 10) {
            if content.showRestore {
                Button("Restore purchases") { Task { await restore() } }
                    .font(.footnote)
                    .foregroundColor(muted)
            }
            // The legal links are drawn whatever showFooter says: Apple
            // rejects subscription paywalls without them.
            HStack(spacing: 16) {
                if let terms = state.termsURL { Link("Terms of Use", destination: terms) }
                if let privacy = state.privacyURL { Link("Privacy Policy", destination: privacy) }
            }
            .font(.footnote)
            .foregroundColor(muted)
            if content.showFooter, let disclaimer = content.footer.disclaimer, !disclaimer.isEmpty {
                Text(disclaimer).font(.caption2).foregroundColor(muted).multilineTextAlignment(.center)
            }
            #if DEBUG
            if state.isMissingLegalLinks {
                Text("Subfay: add Terms of Use and Privacy Policy links to this paywall in the dashboard. App Review rejects subscriptions without them.")
                    .font(.caption2).foregroundColor(.orange).multilineTextAlignment(.center)
            }
            #endif
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Actions

    private func load() async {
        loading = true
        message = nil
        defer { loading = false }
        do {
            state = try await Subfay.getPaywall()
        } catch {
            message = error.localizedDescription
        }
    }

    private func buy() async {
        guard let plan = state?.selectedPlan, state?.canPurchase == true else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            let result = try await Subfay.purchase(plan: plan)
            switch result {
            case .cancelled:
                return
            case .pending:
                message = "Your purchase is waiting for approval."
            case .rejected(let verdict):
                message = verdict.errorMessage ?? "The purchase could not be confirmed."
            case .purchased:
                break
            }
            onPurchase?(result)
        } catch {
            message = error.localizedDescription
        }
    }

    private func restore() async {
        busy = true
        message = nil
        defer { busy = false }
        do {
            let result = try await Subfay.restorePurchases()
            if result.validCount == 0 { message = "No purchases to restore." }
            onRestore?(result)
            state = try? await Subfay.getPaywall()
        } catch {
            message = error.localizedDescription
        }
    }

    private func close() {
        if let onClose = onClose { onClose() } else { dismiss() }
    }
}

extension Color {
    /// "#RGB", "#RRGGBB" or "#AARRGGBB"; anything else is gray.
    init(subfayHex hex: String) {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        if text.count == 3 { text = text.map { "\($0)\($0)" }.joined() }
        var value: UInt64 = 0
        guard (text.count == 6 || text.count == 8), Scanner(string: text).scanHexInt64(&value) else {
            self = .gray
            return
        }
        let a = text.count == 8 ? Double((value >> 24) & 0xFF) / 255 : 1
        self.init(.sRGB,
                  red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255,
                  opacity: a)
    }
}
#endif
