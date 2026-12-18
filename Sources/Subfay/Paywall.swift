import Foundation

/// A paywall designed in the Subfay dashboard. Follows the paywall config v1
/// contract shared by every Subfay SDK.
public struct PaywallConfig: Decodable, Equatable {
    public var version: Int
    /// "single", "comparison" or "features".
    public var template: String
    public var theme: PaywallTheme
    public var content: PaywallContent
    public var planOverrides: [String: PaywallPlanOverride]

    enum CodingKeys: String, CodingKey { case version, template, theme, content, planOverrides }

    public init(version: Int = 1, template: String = PaywallTemplate.comparison, theme: PaywallTheme = PaywallTheme(),
                content: PaywallContent = PaywallContent(), planOverrides: [String: PaywallPlanOverride] = [:]) {
        self.version = version
        self.template = template
        self.theme = theme
        self.content = content
        self.planOverrides = planOverrides
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 1
        template = (try? c.decodeIfPresent(String.self, forKey: .template)) ?? PaywallTemplate.comparison
        theme = (try? c.decodeIfPresent(PaywallTheme.self, forKey: .theme)) ?? PaywallTheme()
        content = (try? c.decodeIfPresent(PaywallContent.self, forKey: .content)) ?? PaywallContent()
        planOverrides = (try? c.decodeIfPresent([String: PaywallPlanOverride].self, forKey: .planOverrides)) ?? [:]
    }

    /// Parses the dashboard JSON. Nil when empty, unreadable or a newer version
    /// this SDK does not know, so the app falls back to its own screen.
    public static func parse(_ json: String?) -> PaywallConfig? {
        guard let json = json, !json.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let data = json.data(using: .utf8),
              let config = try? JSONDecoder().decode(PaywallConfig.self, from: data)
        else { return nil }
        return config.version > 1 ? nil : config
    }
}

public enum PaywallTemplate {
    /// One highlighted plan, then features.
    public static let single = "single"
    /// All plans as selectable cards.
    public static let comparison = "comparison"
    /// Feature list, then all plans.
    public static let features = "features"
}

public struct PaywallTheme: Decodable, Equatable {
    public var primaryColor: String = "#6366F1"
    public var backgroundColor: String = "#FFFFFF"
    public var textColor: String = "#0F172A"
    public var mutedTextColor: String = "#64748B"
    public var cornerRadius: Double = 12
    /// "system" or "rounded".
    public var font: String = "system"

    public init() {}

    enum CodingKeys: String, CodingKey { case primaryColor, backgroundColor, textColor, mutedTextColor, cornerRadius, font }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PaywallTheme.defaults
        primaryColor = (try? c.decodeIfPresent(String.self, forKey: .primaryColor)) ?? d.primaryColor
        backgroundColor = (try? c.decodeIfPresent(String.self, forKey: .backgroundColor)) ?? d.backgroundColor
        textColor = (try? c.decodeIfPresent(String.self, forKey: .textColor)) ?? d.textColor
        mutedTextColor = (try? c.decodeIfPresent(String.self, forKey: .mutedTextColor)) ?? d.mutedTextColor
        cornerRadius = (try? c.decodeIfPresent(Double.self, forKey: .cornerRadius)) ?? d.cornerRadius
        font = (try? c.decodeIfPresent(String.self, forKey: .font)) ?? d.font
    }

    private static let defaults = PaywallTheme()
}

public struct PaywallFeature: Decodable, Equatable {
    public var icon: String
    public var text: String

    enum CodingKeys: String, CodingKey { case icon, text }

    public init(icon: String = "", text: String) {
        self.icon = icon
        self.text = text
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        icon = (try? c.decodeIfPresent(String.self, forKey: .icon)) ?? ""
        text = (try? c.decodeIfPresent(String.self, forKey: .text)) ?? ""
    }
}

public struct PaywallFooter: Decodable, Equatable {
    public var termsUrl: String?
    public var privacyUrl: String?
    public var disclaimer: String?

    public init(termsUrl: String? = nil, privacyUrl: String? = nil, disclaimer: String? = nil) {
        self.termsUrl = termsUrl
        self.privacyUrl = privacyUrl
        self.disclaimer = disclaimer
    }
}

public struct PaywallContent: Decodable, Equatable {
    public var title: String = ""
    public var subtitle: String = ""
    public var heroImageUrl: String?
    public var logoUrl: String?
    public var features: [PaywallFeature] = []
    public var ctaLabel: String = "Continue"
    public var highlightPlanIdentifier: String?
    public var showRestore: Bool = true
    public var showCloseButton: Bool = true
    /// Shows `footer.disclaimer`. Does not hide the legal links.
    public var showFooter: Bool = true
    /// Mark the user's current plan and label the others Upgrade/Downgrade.
    public var showPlanStatus: Bool = true
    public var footer: PaywallFooter = PaywallFooter()

    public init() {}

    enum CodingKeys: String, CodingKey {
        case title, subtitle, heroImageUrl, logoUrl, features, ctaLabel, highlightPlanIdentifier,
             showRestore, showCloseButton, showFooter, showPlanStatus, footer
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        subtitle = (try? c.decodeIfPresent(String.self, forKey: .subtitle)) ?? ""
        heroImageUrl = try? c.decodeIfPresent(String.self, forKey: .heroImageUrl)
        logoUrl = try? c.decodeIfPresent(String.self, forKey: .logoUrl)
        features = (try? c.decodeIfPresent([PaywallFeature].self, forKey: .features)) ?? []
        ctaLabel = (try? c.decodeIfPresent(String.self, forKey: .ctaLabel)) ?? "Continue"
        highlightPlanIdentifier = try? c.decodeIfPresent(String.self, forKey: .highlightPlanIdentifier)
        showRestore = (try? c.decodeIfPresent(Bool.self, forKey: .showRestore)) ?? true
        showCloseButton = (try? c.decodeIfPresent(Bool.self, forKey: .showCloseButton)) ?? true
        showFooter = (try? c.decodeIfPresent(Bool.self, forKey: .showFooter)) ?? true
        showPlanStatus = (try? c.decodeIfPresent(Bool.self, forKey: .showPlanStatus)) ?? true
        footer = (try? c.decodeIfPresent(PaywallFooter.self, forKey: .footer)) ?? PaywallFooter()
    }
}

public struct PaywallPlanOverride: Decodable, Equatable {
    public var badge: String?
    public var subtitle: String?

    public init(badge: String? = nil, subtitle: String? = nil) {
        self.badge = badge
        self.subtitle = subtitle
    }
}

public enum PlanStatus: Equatable {
    case none, current, upgrade, downgrade

    public var label: String {
        switch self {
        case .current: return "Current plan"
        case .upgrade: return "Upgrade \u{2191}"
        case .downgrade: return "Downgrade \u{2193}"
        case .none: return ""
        }
    }
}

/// The paywall's behaviour without any UI: the starting selection, which plans
/// can be chosen, Current/Upgrade/Downgrade labels, badges, the button text,
/// and whether the button may be pressed. `SubfayPaywallView` draws from this;
/// use it directly to build your own screen that behaves the same way.
public struct PaywallState {
    public let offering: CurrentOffering?
    /// The design, or nil when the offering has none (show your own screen).
    public let config: PaywallConfig?
    public let plans: [OfferingPlan]
    public let currentPlanIdentifier: String?
    /// Store prices by store product id, from the App Store on this device.
    public var prices: [String: StoreProduct]
    public private(set) var selectedPlanIdentifier: String?

    public init(offering: CurrentOffering?, prices: [String: StoreProduct] = [:]) {
        self.offering = offering
        config = offering?.paywall?.parsedConfig
        plans = offering?.plans ?? []
        currentPlanIdentifier = offering?.currentPlan?.identifier
        self.prices = prices
        selectedPlanIdentifier = nil
        selectedPlanIdentifier = initialSelection()
    }

    public var hasPaywall: Bool { config != nil }
    public var template: String { config?.template ?? PaywallTemplate.comparison }

    public var selectedPlan: OfferingPlan? {
        plans.first { $0.identifier == selectedPlanIdentifier }
            ?? plans.first { $0.identifier != currentPlanIdentifier }
            ?? plans.first
    }

    /// The plan the "single" template shows: the highlighted one, else the first.
    public var highlightPlan: OfferingPlan? {
        plans.first { $0.identifier == config?.content.highlightPlanIdentifier } ?? plans.first
    }

    private var statusEnabled: Bool {
        config?.content.showPlanStatus != false
            && !(currentPlanIdentifier ?? "").isEmpty
            && offering?.currentPlan != nil
    }

    public func status(for plan: OfferingPlan) -> PlanStatus {
        guard statusEnabled, let current = offering?.currentPlan else { return .none }
        if plan.identifier == currentPlanIdentifier { return .current }
        if plan.grade > current.grade { return .upgrade }
        if plan.grade < current.grade { return .downgrade }
        return .none
    }

    /// The user's current plan cannot be bought again.
    public func canSelect(_ plan: OfferingPlan) -> Bool { status(for: plan) != .current }

    public func isSelected(_ plan: OfferingPlan) -> Bool {
        selectedPlanIdentifier == plan.identifier && status(for: plan) != .current
    }

    /// Selects a plan. Returns false, changing nothing, for the current plan.
    @discardableResult
    public mutating func select(_ plan: OfferingPlan) -> Bool {
        guard canSelect(plan), plans.contains(plan) else { return false }
        selectedPlanIdentifier = plan.identifier
        return true
    }

    public func badge(for plan: OfferingPlan) -> String? {
        nonEmpty(planOverride(plan)?.badge) ?? nonEmpty(plan.promoBadge)
    }

    public func subtitle(for plan: OfferingPlan) -> String? {
        nonEmpty(planOverride(plan)?.subtitle) ?? nonEmpty(plan.promoDescription)
    }

    /// The App Store's localized price for the plan's first product, or nil
    /// while it is unknown. The server never sends a price.
    public func price(for plan: OfferingPlan) -> String? {
        plan.storeProductId.flatMap { prices[$0]?.displayPrice }
    }

    /// "Upgrade", "Downgrade", or the designed call to action (default "Continue").
    public var ctaLabel: String {
        switch selectedPlan.map(status(for:)) ?? PlanStatus.none {
        case .upgrade: return "Upgrade"
        case .downgrade: return "Downgrade"
        default: return nonEmpty(config?.content.ctaLabel) ?? "Continue"
        }
    }

    /// The purchase button works only when a plan is chosen, it is not the
    /// current plan, and the App Store gave its price: nobody should be charged
    /// an amount they could not see.
    public var canPurchase: Bool {
        guard let plan = selectedPlan, canSelect(plan) else { return false }
        return price(for: plan) != nil
    }

    public var termsURL: URL? { Self.httpURL(config?.content.footer.termsUrl) }
    public var privacyURL: URL? { Self.httpURL(config?.content.footer.privacyUrl) }

    /// True when a subscription is on sale without both legal links. The API
    /// refuses to save such a paywall; the view warns in debug builds.
    public var isMissingLegalLinks: Bool {
        let sellsSubscription = plans.contains { plan in plan.products.contains { $0.type.lowercased() == "subscription" } }
        return sellsSubscription && (termsURL == nil || privacyURL == nil)
    }

    static func httpURL(_ raw: String?) -> URL? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty,
              let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host != nil
        else { return nil }
        return url
    }

    private func planOverride(_ plan: OfferingPlan) -> PaywallPlanOverride? { config?.planOverrides[plan.identifier] }

    private func initialSelection() -> String? {
        let selectable = plans.filter { $0.identifier != currentPlanIdentifier }
        if let highlight = config?.content.highlightPlanIdentifier, !highlight.isEmpty,
           selectable.contains(where: { $0.identifier == highlight }) {
            return highlight
        }
        return selectable.first?.identifier ?? plans.first?.identifier
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let value = value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return value
    }
}
