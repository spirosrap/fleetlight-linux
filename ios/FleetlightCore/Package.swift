// swift-tools-version:5.10
// The app's logic without UI: the feed, choosing an observer, alerts and wording.
// It builds on macOS, iOS and Linux, so `swift test` runs anywhere.
import PackageDescription

let package = Package(
    name: "FleetlightCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "FleetlightCore", targets: ["FleetlightCore"])],
    targets: [
        .target(name: "FleetlightCore"),
        .testTarget(name: "FleetlightCoreTests", dependencies: ["FleetlightCore"], resources: [.copy("Fixtures")]),
    ]
)
