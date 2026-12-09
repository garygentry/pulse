import Foundation
import NotificationsCore
@preconcurrency import UserNotifications

/// The notification-center operations the module uses. A protocol so tests and Debug wiring can stub permission and
/// record calls.
public protocol NotificationCenterClient: Sendable {
  func requestAuthorization(_ options: UNAuthorizationOptions) async throws -> Bool
  func notificationSettings() async -> PermissionSnapshot
  func setCategories(_ categories: Set<UNNotificationCategory>)
  func removeAllDelivered()
  func setBadgeCount(_ count: Int) async throws
  #if DEBUG
  /// Debug injection only; absent from Release builds.
  func add(_ request: UNNotificationRequest) async throws
  #endif
}

/// Forwards to `UNUserNotificationCenter.current()`.
struct LiveNotificationCenterClient: NotificationCenterClient {
  private var center: UNUserNotificationCenter { .current() }
  func requestAuthorization(_ options: UNAuthorizationOptions) async throws -> Bool {
    try await center.requestAuthorization(options: options)
  }
  func notificationSettings() async -> PermissionSnapshot { PermissionSnapshot(await center.notificationSettings()) }
  func setCategories(_ categories: Set<UNNotificationCategory>) { center.setNotificationCategories(categories) }
  func removeAllDelivered() { center.removeAllDeliveredNotifications() }
  func setBadgeCount(_ count: Int) async throws { try await center.setBadgeCount(count) }
  #if DEBUG
  func add(_ request: UNNotificationRequest) async throws { try await center.add(request) }
  #endif
}

extension PermissionSnapshot {
  /// Maps the system settings. Alert style `.none` counts as `.disabled`; an unknown authorisation counts as denied.
  init(_ s: UNNotificationSettings) {
    func map(_ v: UNNotificationSetting) -> Setting {
      switch v {
      case .enabled: .enabled
      case .disabled: .disabled
      default: .notSupported
      }
    }
    let auth: Authorization = switch s.authorizationStatus {
    case .notDetermined: .notDetermined
    case .denied: .denied
    case .authorized: .authorized
    case .provisional: .provisional
    case .ephemeral: .ephemeral
    @unknown default: .denied
    }
    self.init(authorization: auth, lockScreen: map(s.lockScreenSetting),
              notificationCenter: map(s.notificationCenterSetting),
              alertStyle: s.alertStyle == .none ? .disabled : .enabled,
              timeSensitive: map(s.timeSensitiveSetting))
  }
}
