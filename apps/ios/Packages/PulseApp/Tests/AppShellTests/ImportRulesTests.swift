import Foundation
import Testing
import PulseTestSupport

/// One module's "must not import" rule.
struct ImportRule: Sendable, CustomStringConvertible {
  let module: String
  /// Relative to apps/ios.
  let sources: String
  let forbidden: Set<String>
  var description: String { module }
}

/// Every module's `Sources/` is scanned for `import` lines its layer forbids. Conditional imports (inside `#if`)
/// count like any other import. Non-goals: `@_exported` or `canImport` re-exports, string-built imports, transitive
/// package dependencies (the compiler enforces declared ones) and the "may import" column as an allow-list.
@Suite("Module import rules", .tags(.sourceScan))
struct ImportRulesTests {
  static let pulseAppModules: Set<String> = [
    "StatusUI", "ConnectionStore", "AppShell", "Onboarding", "Diagnostics", "Settings", "DebugSupport", "Monitoring",
    "Notifications",
  ]
  /// The monitoring modules: no foundation module may depend on them.
  static let monitoringModules: Set<String> = ["Monitoring", "MonitoringCore"]
  /// The notifications modules: no foundation or monitoring module may depend on them.
  static let notificationsModules: Set<String> = ["Notifications", "NotificationsCore"]
  static let testOnly: Set<String> = ["PulseTestSupport", "PulseMock", "Testing", "XCTest"]
  /// The glance modules: no module that predates them may depend on them. The app and the widget extension may.
  static let glanceModules: Set<String> = ["GlanceCore", "GlanceWidgetsUI", "Glance"]
  /// The rules that predate the glance modules; each forbids all of `glanceModules`.
  static let preGlanceRuleModules: [String] = [
    "PulseKit", "PulseMock", "MonitoringCore", "NotificationsCore", "ConnectionStore", "AppShell", "Onboarding",
    "Diagnostics", "Settings", "DebugSupport", "Monitoring", "Notifications",
  ]

  static let rules: [ImportRule] = [
    .init(module: "PulseKit", sources: "Packages/PulseKit/Sources/PulseKit",
          forbidden: Set<String>(["SwiftUI", "UIKit", "Network"]).union(pulseAppModules).union(monitoringModules)
            .union(notificationsModules).union(testOnly).union(glanceModules)),
    .init(module: "PulseMock", sources: "Packages/PulseKit/Sources/PulseMock",
          forbidden: Set<String>(["SwiftUI", "UIKit", "PulseTestSupport", "Testing", "XCTest"]).union(pulseAppModules)
            .union(monitoringModules).union(notificationsModules).union(glanceModules)),
    .init(module: "MonitoringCore", sources: "Packages/PulseKit/Sources/MonitoringCore",
          forbidden: Set<String>(["SwiftUI", "UIKit", "Charts", "OSLog", "Observation", "AppShell", "ConnectionStore",
                                  "PulseMock", "Monitoring"]).union(notificationsModules).union(testOnly)
            .union(glanceModules)),
    .init(module: "NotificationsCore", sources: "Packages/PulseKit/Sources/NotificationsCore",
          forbidden: Set<String>(["SwiftUI", "UIKit", "Charts", "OSLog", "Observation", "UserNotifications",
                                  "BackgroundTasks", "AppShell", "ConnectionStore", "Onboarding", "PulseMock",
                                  "Monitoring", "MonitoringCore", "Notifications"]).union(testOnly)
            .union(glanceModules)),
    // Shared status presentation, used by the app modules and (later) the widget extension: SwiftUI and PulseKit only.
    .init(module: "StatusUI", sources: "Packages/PulseApp/Sources/StatusUI",
          forbidden: Set<String>(["UIKit"]).union(pulseAppModules).union(glanceModules).union(testOnly)),
    .init(module: "ConnectionStore", sources: "Packages/PulseApp/Sources/ConnectionStore",
          forbidden: Set<String>(["SwiftUI", "UIKit", "AppShell", "Onboarding", "Diagnostics", "Settings", "DebugSupport"])
            .union(monitoringModules).union(notificationsModules).union(testOnly).union(glanceModules)),
    .init(module: "AppShell", sources: "Packages/PulseApp/Sources/AppShell",
          forbidden: Set<String>(["Onboarding", "Diagnostics", "Settings", "DebugSupport"]).union(monitoringModules)
            .union(notificationsModules).union(testOnly).union(glanceModules)),
    .init(module: "Onboarding", sources: "Packages/PulseApp/Sources/Onboarding",
          forbidden: Set<String>(["Settings", "Diagnostics", "DebugSupport"]).union(monitoringModules)
            .union(notificationsModules).union(testOnly).union(glanceModules)),
    .init(module: "Diagnostics", sources: "Packages/PulseApp/Sources/Diagnostics",
          forbidden: Set<String>(["Onboarding", "Settings", "DebugSupport"]).union(monitoringModules)
            .union(notificationsModules).union(testOnly).union(glanceModules)),
    .init(module: "Settings", sources: "Packages/PulseApp/Sources/Settings",
          forbidden: Set<String>(["Onboarding", "DebugSupport"]).union(monitoringModules).union(notificationsModules)
            .union(testOnly).union(glanceModules)),
    .init(module: "DebugSupport", sources: "Packages/PulseApp/Sources/DebugSupport",
          forbidden: Set<String>(["AppShell", "Onboarding"]).union(monitoringModules).union(notificationsModules)
            .union(testOnly).union(glanceModules)),
    .init(module: "Monitoring", sources: "Packages/PulseApp/Sources/Monitoring",
          forbidden: Set<String>(["UIKit", "Onboarding", "Settings", "Diagnostics", "DebugSupport"])
            .union(notificationsModules).union(testOnly).union(glanceModules)),
    .init(module: "Notifications", sources: "Packages/PulseApp/Sources/Notifications",
          forbidden: Set<String>(["Settings", "Diagnostics", "DebugSupport", "Charts"]).union(testOnly)
            .union(glanceModules)),
    .init(module: "GlanceCore", sources: "Packages/PulseKit/Sources/GlanceCore",
          forbidden: Set<String>(["SwiftUI", "UIKit", "WidgetKit", "ActivityKit", "AppIntents", "UserNotifications",
                                  "NotificationsCore", "OSLog", "PulseMock", "GlanceWidgetsUI", "Glance"])
            .union(pulseAppModules).union(testOnly)),
    // Widget and Live Activity UI shared by the widget extension and the app: SwiftUI, WidgetKit, ActivityKit,
    // AppIntents, StatusUI, GlanceCore, MonitoringCore and PulseKit only.
    .init(module: "GlanceWidgetsUI", sources: "Packages/PulseApp/Sources/GlanceWidgetsUI",
          forbidden: Set<String>(["UIKit", "ConnectionStore", "AppShell", "Monitoring", "Notifications",
                                  "NotificationsCore", "Glance", "Onboarding", "Settings", "Diagnostics",
                                  "DebugSupport"]).union(testOnly)),
    // The app-side glance module: everything GlanceWidgetsUI may import plus ConnectionStore, AppShell, Monitoring,
    // Notifications, NotificationsCore and UserNotifications. UIKit only in `glanceUIKitFiles`.
    .init(module: "Glance", sources: "Packages/PulseApp/Sources/Glance",
          forbidden: Set<String>(["Onboarding", "Settings", "Diagnostics", "DebugSupport"]).union(testOnly)),
    .init(module: "Pulse (app)", sources: "Pulse", forbidden: testOnly),
    // The app-extension targets. Their sources sit outside the packages, so `everyModuleHasARule` does not see them.
    .init(module: "PulseWidgets", sources: "PulseWidgets",
          forbidden: Set<String>(["ConnectionStore", "AppShell", "Monitoring", "Notifications", "NotificationsCore",
                                  "Glance", "DebugSupport"]).union(testOnly)),
    .init(module: "PulseNotificationService", sources: "PulseNotificationService",
          forbidden: pulseAppExtensionForbidden.union(testOnly)),
  ]

  /// Every PulseApp module, including the shared-UI and glance modules: the notification service extension imports
  /// none of them.
  static let pulseAppExtensionForbidden: Set<String> = pulseAppModules
    .union(["StatusUI", "GlanceWidgetsUI", "Glance"])

  /// The files allowed to import UIKit in Onboarding: the "Open Settings" button and the camera preview.
  static let onboardingUIKitFiles: Set<String> = ["ScanView.swift", "AVCodeScanner.swift"]

  /// The files allowed to import UIKit in Notifications: the platform adapters for remote registration and device
  /// information.
  static let notificationsUIKitFiles: Set<String> = ["RemoteRegistrar.swift", "DeviceInfo.swift"]

  /// The files allowed to import UIKit in Glance: the background-task assertion for notification actions and the
  /// Live Activity controller.
  static let glanceUIKitFiles: Set<String> = ["ActionResponder.swift", "LiveActivityController.swift"]

  /// "path:line: module must not import X" for every forbidden import in `text`.
  static func violations(in text: String, path: String, rule: ImportRule) -> [String] {
    SourceTree.imports(in: text)
      .filter { rule.forbidden.contains($0.module) }
      .map { "\(path):\($0.line): \(rule.module) must not import \($0.module)" }
  }

  @Test("No module imports what its layer forbids", arguments: rules)
  func respectsLayering(_ rule: ImportRule) throws {
    let files = try SourceTree.swiftFiles(under: rule.sources)
    #expect(!files.isEmpty, "no Swift files under \(rule.sources)")
    for file in files {
      for violation in Self.violations(in: file.text, path: file.path, rule: rule) {
        Issue.record(Comment(rawValue: violation))
      }
    }
  }

  @Test("UIKit in Onboarding is limited to the two permitted files")
  func onboardingUIKitScope() throws {
    let files = try SourceTree.swiftFiles(under: "Packages/PulseApp/Sources/Onboarding")
    #expect(!files.isEmpty, "no Swift files under Packages/PulseApp/Sources/Onboarding")
    for file in files where SourceTree.imports(in: file.text).contains(where: { $0.module == "UIKit" }) {
      let name = String(file.path.split(separator: "/").last ?? "")
      #expect(Self.onboardingUIKitFiles.contains(name), "\(file.path) imports UIKit")
    }
  }

  @Test("UIKit in Notifications is limited to the platform adapters")
  func notificationsUIKitScope() throws {
    let files = try SourceTree.swiftFiles(under: "Packages/PulseApp/Sources/Notifications")
    #expect(!files.isEmpty, "no Swift files under Packages/PulseApp/Sources/Notifications")
    for file in files where SourceTree.imports(in: file.text).contains(where: { $0.module == "UIKit" }) {
      let name = String(file.path.split(separator: "/").last ?? "")
      #expect(Self.notificationsUIKitFiles.contains(name), "\(file.path) imports UIKit")
    }
  }

  @Test("UIKit in Glance is limited to the action responder and the Live Activity controller")
  func glanceUIKitScope() throws {
    let files = try SourceTree.swiftFiles(under: "Packages/PulseApp/Sources/Glance")
    #expect(!files.isEmpty, "no Swift files under Packages/PulseApp/Sources/Glance")
    for file in files where SourceTree.imports(in: file.text).contains(where: { $0.module == "UIKit" }) {
      let name = String(file.path.split(separator: "/").last ?? "")
      #expect(Self.glanceUIKitFiles.contains(name), "\(file.path) imports UIKit")
    }
  }

  @Test("Every source module in the packages has a rule")
  func everyModuleHasARule() throws {
    let root = try SourceTree.root()
    let covered = Set(Self.rules.map(\.sources))
    for package in ["Packages/PulseKit/Sources", "Packages/PulseApp/Sources"] {
      let names = try FileManager.default.contentsOfDirectory(atPath: root.appending(path: package).path)
      for name in names where !name.hasPrefix(".") && name != "pulse-mock" {
        #expect(covered.contains("\(package)/\(name)"), "no import rule for \(package)/\(name)")
      }
    }
  }

  // MARK: Negative fixtures

  static var appShell: ImportRule { rules.first { $0.module == "AppShell" }! }

  @Test("The scanner flags plain, conditional, attributed and kind-qualified forbidden imports")
  func flagsForbiddenImports() {
    let sample = """
      import SwiftUI
      import Onboarding
      #if DEBUG
        import DebugSupport
      #endif
      @testable import Settings
      import struct Diagnostics.DiagnosticsModel
      @_implementationOnly import XCTest
      """
    let found = Self.violations(in: sample, path: "Sample.swift", rule: Self.appShell)
    #expect(found == [
      "Sample.swift:2: AppShell must not import Onboarding",
      "Sample.swift:4: AppShell must not import DebugSupport",
      "Sample.swift:6: AppShell must not import Settings",
      "Sample.swift:7: AppShell must not import Diagnostics",
      "Sample.swift:8: AppShell must not import XCTest",
    ])
  }

  @Test("The scanner allows permitted imports and ignores non-import mentions")
  func allowsPermittedImports() {
    let sample = """
      import SwiftUI
      import ConnectionStore
      import PulseKit
      // The app target imports Onboarding, not AppShell.
      let note = "import Onboarding"
      func importOnboarding() {}
      """
    #expect(Self.violations(in: sample, path: "Sample.swift", rule: Self.appShell).isEmpty)
  }

  @Test("The protection set matches the layering")
  func protectionSet() {
    let byModule = Dictionary(uniqueKeysWithValues: Self.rules.map { ($0.module, $0.forbidden) })
    #expect(byModule["AppShell"]?.isSuperset(of: ["Onboarding", "Diagnostics", "Settings", "DebugSupport"]) == true)
    #expect(byModule["PulseKit"]?.isSuperset(of: ["SwiftUI", "UIKit", "Network"]) == true)
    #expect(byModule["StatusUI"]?.isSuperset(of: Self.pulseAppModules.subtracting(["StatusUI"])) == true,
            "StatusUI may import an app module")
    #expect(byModule["StatusUI"]?.isSuperset(of: ["UIKit", "GlanceCore"]) == true)
    #expect(byModule["StatusUI"]?.contains("SwiftUI") == false)
    #expect(byModule["StatusUI"]?.contains("PulseKit") == false)
    #expect(byModule["AppShell"]?.contains("StatusUI") == false, "AppShell re-exports StatusUI")
    #expect(byModule["ConnectionStore"]?.isSuperset(of: ["SwiftUI", "UIKit", "AppShell"]) == true)
    #expect(byModule["Diagnostics"]?.isSuperset(of: Self.monitoringModules) == true)
    #expect(byModule["MonitoringCore"]?.isSuperset(of: ["SwiftUI", "OSLog", "AppShell", "ConnectionStore"]) == true)
    #expect(byModule["Monitoring"]?.isSuperset(of: ["UIKit", "Diagnostics"]) == true)
    #expect(byModule["NotificationsCore"]?.isSuperset(of: ["SwiftUI", "UIKit", "OSLog", "UserNotifications",
                                                           "BackgroundTasks", "ConnectionStore", "MonitoringCore",
                                                           "Notifications"]) == true)
    #expect(byModule["Notifications"]?.isSuperset(of: ["Settings", "Diagnostics", "DebugSupport"]) == true)
    #expect(byModule["Notifications"]?.contains("UIKit") == false, "Notifications may import UIKit in its adapters")
    for module in ["PulseKit", "PulseMock", "ConnectionStore", "AppShell", "Onboarding", "Diagnostics", "Settings",
                   "DebugSupport"] {
      #expect(byModule[module]?.isSuperset(of: Self.monitoringModules) == true, "\(module) may import monitoring")
    }
    for module in ["PulseKit", "PulseMock", "MonitoringCore", "ConnectionStore", "AppShell", "Onboarding",
                   "Diagnostics", "Settings", "DebugSupport", "Monitoring"] {
      #expect(byModule[module]?.isSuperset(of: Self.notificationsModules) == true,
              "\(module) may import notifications")
    }
    #expect(byModule["PulseWidgets"]?.isSuperset(of: ["ConnectionStore", "AppShell", "Monitoring", "Notifications",
                                                      "NotificationsCore", "Glance", "DebugSupport"]) == true)
    #expect(byModule["PulseNotificationService"]?.isSuperset(of: Self.pulseAppModules) == true,
            "the notification service extension may import a PulseApp module")
    for rule in Self.rules where rule.module != "PulseMock" {
      #expect(rule.forbidden.isSuperset(of: Self.testOnly), "\(rule.module) may import a test-only module")
    }
  }

  @Test("The glance modules stay out of every older module and in reach of the app and widgets")
  func glanceProtection() {
    let byModule = Dictionary(uniqueKeysWithValues: Self.rules.map { ($0.module, $0.forbidden) })
    #expect(Self.preGlanceRuleModules.count == 12)
    for module in Self.preGlanceRuleModules {
      #expect(byModule[module]?.isSuperset(of: Self.glanceModules) == true, "\(module) may import a glance module")
    }
    #expect(byModule["GlanceCore"]?.isSuperset(of: ["SwiftUI", "UIKit", "WidgetKit", "ActivityKit", "AppIntents",
                                                    "UserNotifications", "NotificationsCore", "OSLog",
                                                    "PulseMock"]) == true)
    #expect(byModule["GlanceCore"]?.isSuperset(of: Self.pulseAppModules) == true, "GlanceCore may import PulseApp")
    #expect(byModule["GlanceCore"]?.isSuperset(of: Self.testOnly) == true)
    #expect(byModule["GlanceCore"]?.contains("PulseKit") == false)
    #expect(byModule["GlanceCore"]?.contains("MonitoringCore") == false)
    #expect(byModule["GlanceWidgetsUI"]?.isSuperset(of: ["UIKit", "ConnectionStore", "AppShell", "Monitoring",
                                                         "Notifications", "NotificationsCore", "Glance", "Onboarding",
                                                         "Settings", "Diagnostics", "DebugSupport"]) == true)
    #expect(byModule["GlanceWidgetsUI"]?.isSuperset(of: Self.testOnly) == true)
    for allowed in ["SwiftUI", "WidgetKit", "ActivityKit", "AppIntents", "StatusUI", "GlanceCore", "MonitoringCore",
                    "PulseKit"] {
      #expect(byModule["GlanceWidgetsUI"]?.contains(allowed) == false,
              "GlanceWidgetsUI must be able to import \(allowed)")
    }
    #expect(Self.glanceModules.contains("Glance"))
    #expect(byModule["Glance"]?.isSuperset(of: ["Onboarding", "Settings", "Diagnostics", "DebugSupport"]) == true)
    #expect(byModule["Glance"]?.isSuperset(of: Self.testOnly) == true)
    for allowed in ["SwiftUI", "WidgetKit", "ActivityKit", "AppIntents", "StatusUI", "GlanceCore", "GlanceWidgetsUI",
                    "MonitoringCore", "PulseKit", "ConnectionStore", "AppShell", "Monitoring", "Notifications",
                    "NotificationsCore", "UserNotifications", "UIKit"] {
      #expect(byModule["Glance"]?.contains(allowed) == false, "Glance must be able to import \(allowed)")
    }
    #expect(byModule["Pulse (app)"]?.contains("Glance") == false, "the app must be able to import Glance")
    #expect(byModule["PulseWidgets"]?.contains("GlanceCore") == false, "the widgets must be able to import GlanceCore")
    #expect(byModule["PulseWidgets"]?.contains("GlanceWidgetsUI") == false,
            "the widgets must be able to import GlanceWidgetsUI")
  }
}
