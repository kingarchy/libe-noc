// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LibeNoc",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "LibeNocMac", targets: ["LibeNocMac"])],
    targets: [
        .target(name: "NetworkCounters"),
        .target(name: "NocCore", dependencies: ["NetworkCounters"]),
        .executableTarget(name: "LibeNocMac", dependencies: ["NocCore"]),
        .testTarget(name: "NocCoreTests", dependencies: ["NocCore"]),
        .testTarget(name: "DashboardTests", dependencies: ["LibeNocMac", "NocCore"])
    ]
)
