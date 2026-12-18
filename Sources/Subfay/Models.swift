import Foundation

/// The identified user. `id` is Subfay's customer id, `externalId` your own
/// user id (the one passed to `Subfay.identify`).
public struct Customer: Codable, Equatable {
    public let id: String
    public let externalId: String
    public let isNewCustomer: Bool
    /// Not filled by `identify`; see `Subfay.getCustomerProfile()`.
    public let email: String?
    /// Not filled by `identify`; see `Subfay.getCustomerProfile()`.
    public let displayName: String?

    public init(id: String, externalId: String, isNewCustomer: Bool = false, email: String? = nil, displayName: String? = nil) {
        self.id = id
        self.externalId = externalId
        self.isNewCustomer = isNewCustomer
        self.email = email
        self.displayName = displayName
    }
}

/// The customer's profile, from `GET /customers/me`.
public struct CustomerProfile: Decodable, Equatable {
    public let id: String
    public let externalId: String
    public let email: String?
    public let phone: String?
    public let displayName: String?
    public let country: String?
    public let locale: String?
    public let firstSeenAt: Date?
    public let lastSeenAt: Date?
    /// Lifetime spend in the currency's minor units (e.g. cents).
    public let totalSpent: Int64?
    public let totalSpentCurrency: String?
    public let isActive: Bool?
}

/// Fields to change on the profile. Leave a field nil to keep it.
public struct CustomerUpdate: Encodable {
    public var email: String?
    public var phone: String?
    public var country: String?
    public var locale: String?
    public var displayName: String?

    public init(email: String? = nil, phone: String? = nil, country: String? = nil, locale: String? = nil, displayName: String? = nil) {
        self.email = email
        self.phone = phone
        self.country = country
        self.locale = locale
        self.displayName = displayName
    }
}

/// One active entitlement with its expiry.
public struct EntitlementInfo: Codable, Equatable {
    public let key: String
    public let isActive: Bool
    /// When access ends; nil for lifetime access.
    public let expiresAt: Date?
    public let activeFrom: Date?
    /// The purchase that granted it, when the API says.
    public let source: String?

    public init(key: String, isActive: Bool = true, expiresAt: Date? = nil, activeFrom: Date? = nil, source: String? = nil) {
        self.key = key
        self.isActive = isActive
        self.expiresAt = expiresAt
        self.activeFrom = activeFrom
        self.source = source
    }

    enum CodingKeys: String, CodingKey {
        case key, isActive, expiresAt, activeUntil, activeFrom, source
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decodeIfPresent(String.self, forKey: .key) ?? ""
        isActive = try c.decodeIfPresent(Bool.self, forKey: .isActive) ?? false
        expiresAt = try c.decodeIfPresent(Date.self, forKey: .expiresAt)
            ?? c.decodeIfPresent(Date.self, forKey: .activeUntil)
        activeFrom = try c.decodeIfPresent(Date.self, forKey: .activeFrom)
        source = try c.decodeIfPresent(String.self, forKey: .source)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(key, forKey: .key)
        try c.encode(isActive, forKey: .isActive)
        try c.encodeIfPresent(expiresAt, forKey: .expiresAt)
        try c.encodeIfPresent(activeFrom, forKey: .activeFrom)
        try c.encodeIfPresent(source, forKey: .source)
    }
}

/// The server's verdict on a purchase. The server asks Apple; the app never
/// decides what a purchase is worth.
public struct ValidatePurchaseResult: Decodable, Equatable {
    /// False when Apple said the purchase is not valid; see `errorMessage`.
    public let isValid: Bool
    public let activeEntitlements: [EntitlementInfo]
    public let errorMessage: String?

    public init(isValid: Bool, activeEntitlements: [EntitlementInfo] = [], errorMessage: String? = nil) {
        self.isValid = isValid
        self.activeEntitlements = activeEntitlements
        self.errorMessage = errorMessage
    }

    enum CodingKeys: String, CodingKey { case isValid, activeEntitlements, errorMessage }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isValid = try c.decodeIfPresent(Bool.self, forKey: .isValid) ?? false
        activeEntitlements = try c.decodeIfPresent([EntitlementInfo].self, forKey: .activeEntitlements) ?? []
        errorMessage = try c.decodeIfPresent(String.self, forKey: .errorMessage)
    }
}

/// What happened when the user tried to buy.
public enum PurchaseResult: Equatable {
    /// Apple charged the user and Subfay confirmed it. Entitlements are already
    /// refreshed, so `Subfay.hasEntitlement` reflects the purchase.
    case purchased(ValidatePurchaseResult)
    /// The user closed the App Store sheet. Nothing was charged.
    case cancelled
    /// Waiting on someone else, e.g. Ask to Buy or a payment that needs
    /// approval. Subfay validates it on its own when it completes; watch
    /// `observeEntitlements`.
    case pending
    /// Apple completed the purchase but Subfay did not accept it (see
    /// `errorMessage`). The transaction is left open so it is checked again on
    /// the next launch; the user is not given access.
    case rejected(ValidatePurchaseResult)
}

/// The outcome of `Subfay.restorePurchases()`.
public struct RestoreResult {
    /// One verdict per transaction the App Store returned.
    public let items: [Item]
    /// Active entitlement keys after the restore.
    public let entitlements: [String]

    public var validCount: Int { items.filter { $0.result?.isValid == true }.count }

    public struct Item {
        public let transactionId: String
        public let productId: String
        public let result: ValidatePurchaseResult?
        public let error: SubfayError?
    }
}

public struct ConsumableBalance: Decodable, Equatable {
    public let productId: String
    public let balance: Int64
    public let updatedAt: Date?
}

/// The app's current offering: its plans, the user's plan and the paywall design.
public struct CurrentOffering: Decodable, Equatable {
    /// The plan the identified user is on, for Upgrade/Downgrade labels.
    public let currentPlan: CurrentPlanInfo?
    public let plans: [OfferingPlan]
    /// The dashboard-designed paywall, or nil when the offering has none.
    public let paywall: PaywallInfo?

    public init(currentPlan: CurrentPlanInfo? = nil, plans: [OfferingPlan], paywall: PaywallInfo? = nil) {
        self.currentPlan = currentPlan
        self.plans = plans
        self.paywall = paywall
    }

    enum CodingKeys: String, CodingKey { case currentPlan, plans, paywall }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        currentPlan = try c.decodeIfPresent(CurrentPlanInfo.self, forKey: .currentPlan)
        plans = try c.decodeIfPresent([OfferingPlan].self, forKey: .plans) ?? []
        paywall = try c.decodeIfPresent(PaywallInfo.self, forKey: .paywall)
    }

    /// Every store product id in the offering, in plan order.
    public var storeProductIds: [String] {
        var seen = Set<String>()
        return plans.flatMap { $0.products.map(\.storeProductId) }.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

public struct OfferingPlan: Decodable, Equatable, Identifiable {
    public var id: String { identifier }
    public let identifier: String
    public let displayName: String
    /// E.g. Monthly, Annual, Lifetime.
    public let planType: String
    /// Higher is better; drives the Upgrade/Downgrade labels.
    public let grade: Int
    public let position: Int
    public let promoBadge: String?
    public let promoDescription: String?
    /// A crossed-out "was" price set in the dashboard. Not the store price.
    public let originalDisplayPrice: String?
    public let promoEndDate: Date?
    public let products: [OfferingPlanProduct]

    /// The first product's store id: what the App Store sells for this plan.
    public var storeProductId: String? { products.first?.storeProductId }

    public init(identifier: String, displayName: String, planType: String = "", grade: Int = 0, position: Int = 0,
                promoBadge: String? = nil, promoDescription: String? = nil, originalDisplayPrice: String? = nil,
                promoEndDate: Date? = nil, products: [OfferingPlanProduct]) {
        self.identifier = identifier
        self.displayName = displayName
        self.planType = planType
        self.grade = grade
        self.position = position
        self.promoBadge = promoBadge
        self.promoDescription = promoDescription
        self.originalDisplayPrice = originalDisplayPrice
        self.promoEndDate = promoEndDate
        self.products = products
    }

    enum CodingKeys: String, CodingKey {
        case identifier, displayName, planType, grade, position, promoBadge, promoDescription, originalDisplayPrice, promoEndDate, products
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        identifier = try c.decodeIfPresent(String.self, forKey: .identifier) ?? ""
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        planType = try c.decodeIfPresent(String.self, forKey: .planType) ?? ""
        grade = try c.decodeIfPresent(Int.self, forKey: .grade) ?? 0
        position = try c.decodeIfPresent(Int.self, forKey: .position) ?? 0
        promoBadge = try c.decodeIfPresent(String.self, forKey: .promoBadge)
        promoDescription = try c.decodeIfPresent(String.self, forKey: .promoDescription)
        originalDisplayPrice = try c.decodeIfPresent(String.self, forKey: .originalDisplayPrice)
        promoEndDate = try c.decodeIfPresent(Date.self, forKey: .promoEndDate)
        products = try c.decodeIfPresent([OfferingPlanProduct].self, forKey: .products) ?? []
    }
}

public struct OfferingPlanProduct: Decodable, Equatable {
    public let storeProductId: String
    public let name: String
    public let description: String?
    /// subscription, consumable, nonconsumable…
    public let type: String

    public init(storeProductId: String, name: String = "", description: String? = nil, type: String = "subscription") {
        self.storeProductId = storeProductId
        self.name = name
        self.description = description
        self.type = type
    }

    enum CodingKeys: String, CodingKey { case storeProductId, name, description, type }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        storeProductId = try c.decodeIfPresent(String.self, forKey: .storeProductId) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        description = try c.decodeIfPresent(String.self, forKey: .description)
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? ""
    }
}

public struct CurrentPlanInfo: Decodable, Equatable {
    public let identifier: String
    public let displayName: String?
    public let planType: String?
    public let grade: Int

    public init(identifier: String, displayName: String? = nil, planType: String? = nil, grade: Int) {
        self.identifier = identifier
        self.displayName = displayName
        self.planType = planType
        self.grade = grade
    }

    enum CodingKeys: String, CodingKey { case identifier, displayName, planType, grade }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        identifier = try c.decodeIfPresent(String.self, forKey: .identifier) ?? ""
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
        planType = try c.decodeIfPresent(String.self, forKey: .planType)
        grade = try c.decodeIfPresent(Int.self, forKey: .grade) ?? 0
    }
}

/// The paywall attached to the offering.
public struct PaywallInfo: Decodable, Equatable {
    public let template: String?
    /// Raw JSON (theme, content, planOverrides). See `parsedConfig`.
    public let config: String?

    public init(template: String?, config: String?) {
        self.template = template
        self.config = config
    }

    /// The parsed design, or nil when there is none or it cannot be read.
    public var parsedConfig: PaywallConfig? { PaywallConfig.parse(config) }
}

/// A product as the App Store sells it on this device: the price is the
/// user's own currency and tax, which the server never knows.
public struct StoreProduct: Equatable {
    public let id: String
    public let displayName: String
    public let description: String
    /// Localized, e.g. "₺149,99".
    public let displayPrice: String
    public let price: Decimal
    public let currencyCode: String?
    public let kind: Kind

    public enum Kind: String {
        case autoRenewable, nonRenewable, consumable, nonConsumable, unknown
    }

    public init(id: String, displayName: String, description: String = "", displayPrice: String, price: Decimal, currencyCode: String? = nil, kind: Kind) {
        self.id = id
        self.displayName = displayName
        self.description = description
        self.displayPrice = displayPrice
        self.price = price
        self.currencyCode = currencyCode
        self.kind = kind
    }
}

// MARK: - Dates

/// .NET writes dates with up to seven fractional digits and sometimes without
/// a zone; Foundation's ISO 8601 parser takes neither, so this does it by hand.
enum SubfayDate {
    static func parse(_ raw: String) -> Date? {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if s.isEmpty { return nil }

        // Split off the zone: Z, +hh:mm or -hh:mm after the time part.
        var zone = "Z"
        if s.hasSuffix("Z") || s.hasSuffix("z") {
            s.removeLast()
        } else if let tIndex = s.firstIndex(of: "T"),
                  let signIndex = s[tIndex...].lastIndex(where: { $0 == "+" || $0 == "-" }) {
            zone = String(s[signIndex...])
            s = String(s[..<signIndex])
        }

        // Keep at most milliseconds.
        var fraction = ""
        if let dot = s.firstIndex(of: ".") {
            fraction = String(s[s.index(after: dot)...].prefix(3))
            s = String(s[..<dot])
        }
        while fraction.count < 3 { fraction += "0" }

        let normalized = "\(s).\(fraction)\(zone == "Z" ? "Z" : zone)"
        return formatter.date(from: normalized)
    }

    static func format(_ date: Date) -> String { formatter.string(from: date) }

    private static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
}

extension JSONDecoder {
    static var subfay: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { d in
            let c = try d.singleValueContainer()
            let raw = try c.decode(String.self)
            guard let date = SubfayDate.parse(raw) else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unreadable date '\(raw)'")
            }
            return date
        }
        return decoder
    }
}

extension JSONEncoder {
    static var subfay: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, e in
            var c = e.singleValueContainer()
            try c.encode(SubfayDate.format(date))
        }
        return encoder
    }
}
