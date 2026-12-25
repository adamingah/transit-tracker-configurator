// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "TransitTrackerConfigurator",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "NightKit"),
        .target(name: "TrackerCore", dependencies: ["NightKit"]),
        .executableTarget(name: "Configurator", dependencies: ["TrackerCore"]),
        .testTarget(name: "TrackerCoreTests", dependencies: ["TrackerCore"], resources: [.copy("Fixtures")]),
    ],
    cxxLanguageStandard: .cxx17
)
