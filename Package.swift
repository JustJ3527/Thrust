// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Thrust",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "ThrustCore"),
        .executableTarget(name: "Thrust", dependencies: ["ThrustCore"]),
        .executableTarget(name: "thrust-probe", dependencies: ["ThrustCore"]),
        .executableTarget(name: "thrust-fan", dependencies: ["ThrustCore"]),
        .testTarget(name: "ThrustCoreTests", dependencies: ["ThrustCore"]),
    ],
    swiftLanguageModes: [.v5]
)
