import Foundation
import NotificationsCore
import OSLog
import PulseKit
import Synchronization
@preconcurrency import UserNotifications

/// A `Sendable` value copy of the parts of `UNNotificationResponse` the app uses. The response object never leaves the
/// delegate method.
public struct CapturedResponse: Sendable, Equatable {
  /// Monotonic per process, in arrival order. The buffer drops a response older than one already seen, because
  /// separate main-actor tasks are not guaranteed to run in submission order.
  public let sequence: UInt64
  /// After fallbacks and validation. `deliveredAt` is `UNNotification.date`.
  public let notification: InterpretedNotification
  public let action: ResponseAction

  public init(sequence: UInt64, notification: InterpretedNotification, action: ResponseAction) {
    self.sequence = sequence
    self.notification = notification
    self.action = action
  }
}

/// The response's action identifier, reduced.
public enum ResponseAction: Sendable, Equatable {
  /// `UNNotificationDefaultActionIdentifier`.
  case open
  /// `UNNotificationDismissActionIdentifier`. Only for `.customDismissAction` categories, which are never registered.
  case dismiss
  /// A contributor's action. Routed like `.open`.
  case custom(String)

  init(identifier: String) {
    switch identifier {
    case UNNotificationDefaultActionIdentifier: self = .open
    case UNNotificationDismissActionIdentifier: self = .dismiss
    default: self = .custom(identifier)
    }
  }
}

/// The `UNUserNotificationCenter` delegate, set at launch.
///
/// Concurrency: not actor-isolated. `final`, with immutable `Sendable` stored properties (a `@Sendable` closure and a
/// `Mutex`), so it is `Sendable` without `@unchecked`. Both delegate methods are `nonisolated`; UserNotifications may
/// call them on any thread. Only the completion-handler variants are implemented, so no non-`Sendable`
/// `UNNotificationResponse` is held across a suspension point. `userInfo` is consumed synchronously and only a
/// `CapturedResponse` leaves.
public final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable {
  private let sink: @Sendable (CapturedResponse) -> Void
  private let sequence = Mutex<UInt64>(0)

  public init(sink: @escaping @Sendable (CapturedResponse) -> Void) {
    self.sink = sink
  }

  /// Foreground presentation, the same for any server or screen. Never interprets the payload.
  public nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void
  ) {
    let content = notification.request.content
    completionHandler(Self.presentationOptions(hasSound: Self.hasSound(content.sound != nil,
                                                                       userInfo: content.userInfo)))
  }

  /// A tap: copy, complete at once, interpret, forward. Never holds the completion handler.
  public nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping @Sendable () -> Void
  ) {
    capture(userInfo: response.notification.request.content.userInfo,
            deliveredAt: response.notification.date,
            actionIdentifier: response.actionIdentifier,
            completion: completionHandler)
  }

  /// The body of `didReceive`, testable without a `UNNotificationResponse`.
  /// Order: copy → `completion()` → interpret → log → `sink`.
  func capture(userInfo: [AnyHashable: Any], deliveredAt: Date, actionIdentifier: String, completion: () -> Void) {
    #if DEBUG
    DebugTapTiming.recordDidReceive()
    #endif
    let info = userInfo
    let action = ResponseAction(identifier: actionIdentifier)
    completion()
    let interpreted = PayloadInterpreter.interpret(userInfo: info, deliveredAt: deliveredAt)
    let kind = Self.logName(interpreted.kind)
    let outcome = interpreted.decodeOutcome.rawValue
    PushLog.logger.info("push.payload.decode kind=\(kind, privacy: .public) outcome=\(outcome, privacy: .public)")
    let next = sequence.withLock { value -> UInt64 in
      value &+= 1
      return value
    }
    sink(CapturedResponse(sequence: next, notification: interpreted, action: action))
  }

  static func logName(_ kind: InterpretedKind) -> String {
    switch kind {
    case .alert: "alert"
    case .summary: "summary"
    case .test: "test"
    case .unknownKind: "unknownKind"
    case .undecodable: "undecodable"
    }
  }

  /// Banner, list and badge always; sound only when the payload asks for it.
  static func presentationOptions(hasSound: Bool) -> UNNotificationPresentationOptions {
    hasSound ? [.banner, .list, .sound, .badge] : [.banner, .list, .badge]
  }

  /// Sound when the content carries one or `aps.sound` is present.
  static func hasSound(_ contentHasSound: Bool, userInfo: [AnyHashable: Any]) -> Bool {
    if contentHasSound { return true }
    guard let aps = userInfo["aps"] as? [String: Any] else { return false }
    return aps["sound"] != nil
  }
}
