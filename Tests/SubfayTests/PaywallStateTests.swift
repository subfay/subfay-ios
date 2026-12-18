import XCTest
@testable import Subfay

final class PaywallStateTests: XCTestCase {
    private func plan(_ id: String, grade: Int, product: String? = nil, badge: String? = nil, type: String = "subscription") -> OfferingPlan {
        OfferingPlan(identifier: id, displayName: id.capitalized, planType: type, grade: grade, position: grade,
                     promoBadge: badge, products: product.map { [OfferingPlanProduct(storeProductId: $0, type: type)] } ?? [])
    }

    private func offering(config: String?, current: String? = nil, currentGrade: Int = 0) -> CurrentOffering {
        CurrentOffering(
            currentPlan: current.map { CurrentPlanInfo(identifier: $0, grade: currentGrade) },
            plans: [plan("basic", grade: 1, product: "basic_m"), plan("pro", grade: 2, product: "pro_m", badge: "Popular"), plan("max", grade: 3, product: "max_m")],
            paywall: PaywallInfo(template: "comparison", config: config))
    }

    private let price: [String: StoreProduct] = [
        "basic_m": StoreProduct(id: "basic_m", displayName: "Basic", displayPrice: "$1.99", price: 1.99, kind: .autoRenewable),
        "pro_m": StoreProduct(id: "pro_m", displayName: "Pro", displayPrice: "$4.99", price: 4.99, kind: .autoRenewable)
    ]

    private let links = "\"footer\":{\"termsUrl\":\"https://example.com/terms\",\"privacyUrl\":\"https://example.com/privacy\"}"

    func testHighlightedPlanStartsSelected() {
        let state = PaywallState(offering: offering(config: "{\"version\":1,\"content\":{\"highlightPlanIdentifier\":\"pro\",\(links)}}"), prices: price)
        XCTAssertEqual(state.selectedPlan?.identifier, "pro")
        XCTAssertEqual(state.badge(for: state.plans[1]), "Popular")
        XCTAssertTrue(state.canPurchase)
        XCTAssertEqual(state.ctaLabel, "Continue")
    }

    func testCurrentPlanCannotBeBoughtAndStatusLabels() {
        var state = PaywallState(offering: offering(config: "{\"version\":1,\"content\":{\(links)}}", current: "basic", currentGrade: 1), prices: price)
        XCTAssertEqual(state.selectedPlan?.identifier, "pro")
        XCTAssertEqual(state.status(for: state.plans[0]), .current)
        XCTAssertEqual(state.status(for: state.plans[1]), .upgrade)
        let basic = state.plans[0]
        XCTAssertFalse(state.select(basic))
        XCTAssertEqual(state.ctaLabel, "Upgrade")
    }

    func testNoStorePriceMeansNoPurchase() {
        var state = PaywallState(offering: offering(config: "{\"version\":1,\"content\":{\(links)}}"), prices: price)
        let max = state.plans[2]
        XCTAssertTrue(state.select(max))
        XCTAssertNil(state.price(for: max))
        XCTAssertFalse(state.canPurchase)
    }

    func testLegalLinks() {
        let missing = PaywallState(offering: offering(config: "{\"version\":1,\"content\":{\"showFooter\":false}}"), prices: price)
        XCTAssertTrue(missing.isMissingLegalLinks)

        let unsafe = PaywallState(offering: offering(config: "{\"version\":1,\"content\":{\"footer\":{\"termsUrl\":\"javascript:alert(1)\",\"privacyUrl\":\"https://example.com/p\"}}}"))
        XCTAssertNil(unsafe.termsURL)
        XCTAssertTrue(unsafe.isMissingLegalLinks)

        let ok = PaywallState(offering: offering(config: "{\"version\":1,\"content\":{\"showFooter\":false,\(links)}}"))
        XCTAssertEqual(ok.termsURL?.absoluteString, "https://example.com/terms")
        XCTAssertFalse(ok.isMissingLegalLinks)
    }

    func testNewerOrBrokenConfigFallsBack() {
        XCTAssertNil(PaywallConfig.parse("{\"version\":2}"))
        XCTAssertNil(PaywallConfig.parse("not json"))
        XCTAssertNil(PaywallConfig.parse(""))
        XCTAssertFalse(PaywallState(offering: offering(config: "{\"version\":2}")).hasPaywall)
    }

    func testUnknownFieldsAreIgnored() throws {
        let config = try XCTUnwrap(PaywallConfig.parse("{\"version\":1,\"template\":\"features\",\"future\":{\"x\":1},\"theme\":{\"primaryColor\":\"#FF0000\",\"cornerRadius\":\"bad\"},\"content\":{\"title\":\"Go Pro\",\"features\":[{\"text\":\"No ads\"}]}}"))
        XCTAssertEqual(config.template, "features")
        XCTAssertEqual(config.theme.primaryColor, "#FF0000")
        XCTAssertEqual(config.theme.cornerRadius, 12)
        XCTAssertEqual(config.content.title, "Go Pro")
        XCTAssertEqual(config.content.features.first?.text, "No ads")
    }
}
