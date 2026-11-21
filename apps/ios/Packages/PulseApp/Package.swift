// swift-tools-version: 6.2
import PackageDescription

let swift6: [SwiftSetting] = [.swiftLanguageMode(.v6)]
let testSupport: Target.Dependency = .product(name: "PulseTestSupport", package: "PulseKit")

let package = Package(
  name: "PulseApp",
  defaultLocalization: "en",
  platforms: [.iOS("26.0")],
  products: [
    .library(name: "ConnectionStore", targets: ["ConnectionStore"]),
    .library(name: "AppShell", targets: ["AppShell"]),
    .library(name: "Onboarding", targets: ["Onboarding"]),
    .library(name: "Diagnostics", targets: ["Diagnostics"]),
    .library(name: "Settings", targets: ["Settings"]),
    .library(name: "DebugSupport", targets: ["DebugSupport"]),
  ],
  dependencies: [.package(path: "../PulseKit")],
  targets: [
    .target(name: "ConnectionStore",
            dependencies: [.product(name: "PulseKit", package: "PulseKit")],
            swiftSettings: swift6),
    .target(name: "AppShell",
            dependencies: ["ConnectionStore", .product(name: "PulseKit", package: "PulseKit")],
            resources: [.process("Resources")],
            swiftSettings: swift6),
    .target(name: "Onboarding",
            dependencies: ["AppShell", "ConnectionStore", .product(name: "PulseKit", package: "PulseKit")],
            resources: [.process("Resources")],
            swiftSettings: swift6),
    .target(name: "Diagnostics",
            dependencies: ["AppShell", "ConnectionStore", .product(name: "PulseKit", package: "PulseKit")],
            resources: [.process("Resources")],
            swiftSettings: swift6),
    .target(name: "Settings",
            dependencies: ["AppShell", "ConnectionStore", "Diagnostics",
                           .product(name: "PulseKit", package: "PulseKit")],
            resources: [.process("Resources")],
            swiftSettings: swift6),
    .target(name: "DebugSupport",
            dependencies: ["ConnectionStore", .product(name: "PulseKit", package: "PulseKit")],
            swiftSettings: swift6),
    .testTarget(name: "ConnectionStoreTests", dependencies: ["ConnectionStore", testSupport]),
    .testTarget(name: "AppShellTests", dependencies: ["AppShell", testSupport]),
    .testTarget(name: "OnboardingTests", dependencies: ["Onboarding", testSupport]),
    .testTarget(name: "SettingsTests", dependencies: ["Settings", testSupport]),
    .testTarget(name: "DiagnosticsTests", dependencies: ["Diagnostics", testSupport]),
    .testTarget(name: "DebugSupportTests", dependencies: ["DebugSupport", testSupport]),
    .testTarget(name: "ReleaseGuardTests",
                dependencies: ["Onboarding", "ConnectionStore", "DebugSupport",
                               .product(name: "PulseKit", package: "PulseKit"), testSupport]),
  ]
)
