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
  /// Sorted-key JSON of the delivered `userInfo`, for local-notice routers. Nil when not valid JSON.
  public let userInfoJSON: Data?

  public init(sequence: UInt64, notification: InterpretedNotification, action: ResponseAction,
              userInfoJSON: Data? = nil) {
    self.sequence = sequence
    self.notification = notification
    self.action = action
    self.userInfoJSON = userInfoJSON
  }
}

/// An action response on its way to the action gate; its completion handler travels beside it.
struct PendingAction: Sendable {
  let sequence: UInt64
  let actionIdentifier: String
  let userText: String?
  let requestIdentifier: String
  let threadIdentifier: String
  let deliveredAt: Date
  let receivedAt: ContinuousClock.Instant
  let notification: InterpretedNotification
  let userInfoJSON: Data?

  /// The response handed to a responder.
  func captured(attribution: PushAttribution?) -> CapturedActionResponse {
    CapturedActionResponse(actionIdentifier: actionIdentifier, userText: userText,
                           requestIdentifier: requestIdentifier, threadIdentifier: threadIdentifier,
                           deliveredAt: deliveredAt, receivedAt: receivedAt, notification: notification,
                           userInfoJSON: userInfoJSON, attribution: attribution)
  }

  /// Today's path for an action no responder claims: routed like a tap, as `.custom`.
  var tapResponse: CapturedResponse {
    CapturedResponse(sequence: sequence, notification: notification, action: .custom(actionIdentifier),
                     userInfoJSON: userInfoJSON)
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
  /// Nil keeps the plain behaviour: every response completes at once.
  private let actionSink: (@Sendable (PendingAction, _ completion: @escaping @Sendable () -> Void) -> Void)?
  private let sequence = Mutex<UInt64>(0)

  /// No action deferral: every response, custom actions included, completes at once.
  public convenience init(sink: @escaping @Sendable (CapturedResponse) -> Void) {
    self.init(sink: sink, actionSink: nil)
  }

  /// With an action sink: a custom action's completion handler is handed to `actionSink`, which owns it.
  init(sink: @escaping @Sendable (CapturedResponse) -> Void,
       actionSink: (@Sendable (PendingAction, _ completion: @escaping @Sendable () -> Void) -> Void)?) {
    self.sink = sink
    self.actionSink = actionSink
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

  /// A tap or an action: copy, then either complete at once and forward, or hand a custom action and its completion
  /// handler to the action sink.
  public nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping @Sendable () -> Void
  ) {
    let request = response.notification.request
    capture(userInfo: request.content.userInfo,
            deliveredAt: response.notification.date,
            actionIdentifier: response.actionIdentifier,
            requestIdentifier: request.identifier,
            threadIdentifier: request.content.threadIdentifier,
            userText: (response as? UNTextInputNotificationResponse)?.userText,
            receivedAt: .now,
            completion: completionHandler)
  }

  /// The body of `didReceive`, testable without a `UNNotificationResponse`.
  /// - Open / dismiss, or no action sink: copy → `completion()` → interpret → log → `sink`.
  /// - Custom action with an action sink: copy → interpret → log → `actionSink(pending, completion)`; the completion
  ///   handler is not called here, the action sink owns it.
  /// `userText` is never logged and never put in a `CapturedResponse`.
  func capture(userInfo: [AnyHashable: Any], deliveredAt: Date, actionIdentifier: String,
               requestIdentifier: String = "", threadIdentifier: String = "", userText: String? = nil,
               receivedAt: ContinuousClock.Instant = .now,
               completion: @escaping @Sendable () -> Void) {
    #if DEBUG
    DebugTapTiming.recordDidReceive()
    #endif
    let info = userInfo
    let action = ResponseAction(identifier: actionIdentifier)
    let json = UserInfoJSON.encode(info)
    if case .custom(let identifier) = action, let actionSink {
      let interpreted = interpretAndLog(info, deliveredAt: deliveredAt)
      let pending = PendingAction(sequence: nextSequence(), actionIdentifier: identifier, userText: userText,
                                  requestIdentifier: requestIdentifier, threadIdentifier: threadIdentifier,
                                  deliveredAt: deliveredAt, receivedAt: receivedAt, notification: interpreted,
                                  userInfoJSON: json)
      actionSink(pending, completion)
      return
    }
    completion()
    let interpreted = interpretAndLog(info, deliveredAt: deliveredAt)
    sink(CapturedResponse(sequence: nextSequence(), notification: interpreted, action: action, userInfoJSON: json))
  }

  private func interpretAndLog(_ info: [AnyHashable: Any], deliveredAt: Date) -> InterpretedNotification {
    let interpreted = PayloadInterpreter.interpret(userInfo: info, deliveredAt: deliveredAt)
    let kind = Self.logName(interpreted.kind)
    let outcome = interpreted.decodeOutcome.rawValue
    PushLog.logger.info("push.payload.decode kind=\(kind, privacy: .public) outcome=\(outcome, privacy: .public)")
    return interpreted
  }

  private func nextSequence() -> UInt64 {
    sequence.withLock { value -> UInt64 in
      value &+= 1
      return value
    }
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
