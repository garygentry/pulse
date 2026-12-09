#if DEBUG
import Foundation
import OSLog
import DebugSupport
import Notifications
import NotificationsCore
import PulseKit
@preconcurrency import UserNotifications

/// Debug-only bridge from launch arguments to `NotificationsPlatform.debugStubbed`. Covered by the UI suites only.
@MainActor
enum DebugNotificationsWiring {
  /// `live` unless a stub token, a stub permission or a start delay is set; then `live` with those replaced.
  static func platform(for args: DebugLaunchArguments, live: NotificationsPlatform) -> NotificationsPlatform {
    guard args.stubAPNsTokenHex != nil || args.stubNotificationPermission != nil
      || args.delayNotificationsStartMs != nil else { return live }
    return .debugStubbed(
      apnsToken: args.stubAPNsTokenHex.map { Data(hexString: $0) },   // parsing guarantees lowercase hex
      permission: args.stubNotificationPermission.map(snapshot(for:)),
      grantsWhenAsked: args.stubNotificationPermission != .denied,
      startDelay: args.delayNotificationsStartMs.map { .milliseconds($0) },   // parsing guarantees 1...60000
      live: live)
  }

  /// The `PermissionSnapshot` for each stub value.
  static func snapshot(for permission: DebugNotificationPermission) -> PermissionSnapshot {
    switch permission {
    case .notDetermined:
      PermissionSnapshot(authorization: .notDetermined, lockScreen: .notSupported, notificationCenter: .notSupported,
                         alertStyle: .notSupported, timeSensitive: .notSupported)
    case .granted:
      PermissionSnapshot(authorization: .authorized, lockScreen: .enabled, notificationCenter: .enabled,
                         alertStyle: .enabled, timeSensitive: .enabled)
    case .denied:
      PermissionSnapshot(authorization: .denied, lockScreen: .disabled, notificationCenter: .disabled,
                         alertStyle: .disabled, timeSensitive: .disabled)
    case .alertsOff:
      PermissionSnapshot(authorization: .authorized, lockScreen: .disabled, notificationCenter: .disabled,
                         alertStyle: .disabled, timeSensitive: .enabled)
    case .timeSensitiveOff:
      PermissionSnapshot(authorization: .authorized, lockScreen: .enabled, notificationCenter: .enabled,
                         alertStyle: .enabled, timeSensitive: .disabled)
    }
  }
}

/// Posts push-payload fixtures as local notifications. Debug only. Covered by the UI suites only.
@MainActor
final class DebugNotificationInjector {
  private let fixtures: DebugPushFixtures?
  private let add: @Sendable (UNNotificationRequest) async throws -> Void
  private let logger = Logger.pulse(.notifications)

  /// `add` posts a request; the app passes a closure over `UNUserNotificationCenter.current().add`.
  init(fixtures: DebugPushFixtures? = DebugPushFixtures(),
       add: @escaping @Sendable (UNNotificationRequest) async throws -> Void) {
    self.fixtures = fixtures
    self.add = add
  }

  /// Injects `scenario`. Never throws: every failure is one `debug.notify.ignored` line, and nothing is posted.
  /// The system authorization is read (not the stub); `.notDetermined` asks for it, which shows Springboard's prompt.
  func inject(scenario: String) async {
    guard let fixtures else { return ignored("environmentMissing", scenario: scenario) }
    let spec: DebugNotificationSpec
    do {
      spec = try fixtures.notification(for: scenario)
    } catch {
      return ignored(error.description, scenario: scenario)
    }

    let center = UNUserNotificationCenter.current()
    var status = await center.notificationSettings().authorizationStatus
    if status == .notDetermined {
      let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
      status = granted ? .authorized : .denied
    }
    guard status == .authorized || status == .provisional || status == .ephemeral else {
      return ignored("notAuthorized", scenario: scenario)
    }

    let request = UNNotificationRequest(identifier: spec.identifier,
                                        content: DebugNotificationContent.make(from: spec), trigger: nil)
    do {
      try await add(request)
    } catch {
      return ignored("addFailed", scenario: scenario)
    }
    logger.info("""
      debug.notify.posted scenario=\(scenario, privacy: .public) \
      level=\(Self.levelName(spec.interruptionLevel), privacy: .public)
      """)
  }

  /// Each launch scenario, in order, awaiting each post before the next, so a firing-then-resolved pair keeps its
  /// order on Springboard.
  func injectAtLaunch(_ scenarios: [String]) async {
    for scenario in scenarios { await inject(scenario: scenario) }
  }

  private func ignored(_ reason: String, scenario: String) {
    logger.notice("debug.notify.ignored reason=\(reason, privacy: .public) scenario=\(scenario, privacy: .public)")
  }

  private static func levelName(_ level: PushInterruptionLevel) -> String {
    switch level {
    case .passive: "passive"
    case .active: "active"
    case .timeSensitive: "timeSensitive"
    }
  }
}

/// The task handed to `handleBackgroundRefresh` by `-PulseDebugBGRefreshNow`. It only logs its completion.
struct DebugBackgroundRefreshTask: BackgroundRefreshTask {
  func setExpirationHandler(_ handler: @escaping @Sendable () -> Void) {}

  func setTaskCompleted(success: Bool) {
    Logger.pulse(.notifications).info("debug.bg.completed success=\(success, privacy: .public)")
  }
}

extension Data {
  /// Bytes from an even-length hex string. Callers pass parsed launch arguments, which are already valid hex; a
  /// stray character ends the conversion early.
  fileprivate init(hexString: String) {
    var bytes: [UInt8] = []
    bytes.reserveCapacity(hexString.utf8.count / 2)
    var index = hexString.startIndex
    while index < hexString.endIndex {
      let next = hexString.index(index, offsetBy: 2, limitedBy: hexString.endIndex) ?? hexString.endIndex
      guard let byte = UInt8(hexString[index..<next], radix: 16) else { break }
      bytes.append(byte)
      index = next
    }
    self.init(bytes)
  }
}
#endif
