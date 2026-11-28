// swift-tools-version: 5.9
import PackageDescription

// WaybookKit holds everything that does not need Apple frameworks: the data model, the
// timeline built from raw events, the store, the work-log text format and (later) the
// policy engine. It builds and tests on Linux, which keeps the logic verifiable without
// a Mac.
let package = Package(
    name: "WaybookKit",
    platforms: [
        .iOS(.v17),
        .watchOS(.v10),
        .macOS(.v13),
    ],
    products: [
        .library(name: "WaybookKit", targets: ["WaybookKit"]),
    ],
    targets: [
        .target(name: "WaybookKit"),
        .testTarget(name: "WaybookKitTests", dependencies: ["WaybookKit"]),
    ]
)
