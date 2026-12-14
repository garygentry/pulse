// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "PulseKit",
  platforms: [.iOS("26.0"), .macOS("26.0")],
  products: [
    .library(name: "PulseKit", targets: ["PulseKit"]),
    .library(name: "MonitoringCore", targets: ["MonitoringCore"]),
    .library(name: "PulseMock", targets: ["PulseMock"]),
    .executable(name: "pulse-mock", targets: ["pulse-mock"]),
    .library(name: "PulseTestSupport", targets: ["PulseTestSupport"]),
    .library(name: "NotificationsCore", targets: ["NotificationsCore"]),
    .library(name: "GlanceCore", targets: ["GlanceCore"]),
  ],
  targets: [
    .target(
      name: "PulseKit",
      swiftSettings: [.swiftLanguageMode(.v6)]
    ),
    .target(
      name: "MonitoringCore",
      dependencies: ["PulseKit"],
      swiftSettings: [.swiftLanguageMode(.v6)]
    ),
    .target(
      name: "NotificationsCore",
      dependencies: ["PulseKit"],
      swiftSettings: [.swiftLanguageMode(.v6)]
    ),
    .target(
      name: "GlanceCore",
      dependencies: ["PulseKit", "MonitoringCore"],
      swiftSettings: [.swiftLanguageMode(.v6)]
    ),
    .target(
      name: "PulseMock",
      dependencies: ["PulseKit"],
      swiftSettings: [.swiftLanguageMode(.v6)]
    ),
    .executableTarget(
      name: "pulse-mock",
      dependencies: ["PulseMock"],
      swiftSettings: [.swiftLanguageMode(.v6)]
    ),
    // Test-only support (TestClock, StubURLProtocol, SourceTree); linked only by test targets.
    .target(name: "PulseTestSupport", dependencies: ["PulseKit"], path: "Tests/PulseTestSupport",
            swiftSettings: [.swiftLanguageMode(.v6)]),
    .testTarget(name: "PulseKitTests", dependencies: ["PulseKit", "PulseMock", "PulseTestSupport"]),
    .testTarget(name: "PulseMockTests", dependencies: ["PulseMock", "PulseTestSupport"]),
    .testTarget(name: "MonitoringCoreTests",
                dependencies: ["MonitoringCore", "PulseMock", "PulseTestSupport"],
                resources: [.copy("Resources/web-monitoring-parity.json")]),
    // PulseMock is test-only here: the tests read contract fixtures through FixtureCatalog.
    .testTarget(name: "NotificationsCoreTests",
                dependencies: ["NotificationsCore", "PulseMock", "PulseTestSupport"]),
    // No resources: scope parity reads the contract through FixtureCatalog, as above.
    .testTarget(name: "GlanceCoreTests",
                dependencies: ["GlanceCore", "PulseMock", "PulseTestSupport"]),
  ]
)
