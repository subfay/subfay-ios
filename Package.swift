// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Subfay",
    platforms: [
        // StoreKit 2, which the SDK uses to run purchases, starts here.
        .iOS(.v15),
        .macOS(.v12),
        .tvOS(.v15),
        .watchOS(.v8)
    ],
    products: [
        .library(
            name: "Subfay",
            targets: ["Subfay"]
        ),
    ],
    targets: [
        .target(name: "Subfay"),
        .testTarget(name: "SubfayTests", dependencies: ["Subfay"])
    ]
)
