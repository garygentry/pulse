import Foundation
import NotificationsCore
import PulseKit

/// Claims notification actions by identifier and runs them. The delegate defers the system's completion handler until
/// `handle` returns or `Timing.actionCompletionCap` passes, whichever is first.
public protocol NotificationActionResponder: Sendable {
  /// True for the action identifiers this responder owns. Called on the main thread; must not block.
  func claims(actionIdentifier: String) -> Bool
  /// Runs the action. Reports every outcome itself, never throws, and should return before the cap.
  @MainActor func handle(_ response: CapturedActionResponse) async
}

/// One action response, copied from `UNNotificationResponse` before the delegate method returns. Never persisted.
public struct CapturedActionResponse: Sendable, Equatable {
  /// `UNNotificationResponse.actionIdentifier`; never the default or dismiss identifier.
  public let actionIdentifier: String
  /// `UNTextInputNotificationResponse.userText`; nil for a plain action. Untrusted; never logged.
  public let userText: String?
  /// The delivered notification's `request.identifier` (the APNs collapse id for Pulse alerts).
  public let requestIdentifier: String
  /// The delivered content's `threadIdentifier`, kept when re-posting.
  public let threadIdentifier: String
  /// `UNNotification.date`.
  public let deliveredAt: Date
  /// When the delegate received the response. The write deadline is measured from here.
  public let receivedAt: ContinuousClock.Instant
  /// `PayloadInterpreter.interpret(userInfo:deliveredAt:)` of the payload.
  public let notification: InterpretedNotification
  /// Sorted-key JSON of the original `userInfo`; nil when it was not a valid JSON object.
  public let userInfoJSON: Data?
  /// Who the notification belongs to. Nil when start-up had not finished within `Timing.actionReadinessHold`.
  public let attribution: PushAttribution?

  /// Memberwise; public for tests in other modules.
  public init(actionIdentifier: String, userText: String?, requestIdentifier: String, threadIdentifier: String,
              deliveredAt: Date, receivedAt: ContinuousClock.Instant, notification: InterpretedNotification,
              userInfoJSON: Data?, attribution: PushAttribution?) {
    self.actionIdentifier = actionIdentifier
    self.userText = userText
    self.requestIdentifier = requestIdentifier
    self.threadIdentifier = threadIdentifier
    self.deliveredAt = deliveredAt
    self.receivedAt = receivedAt
    self.notification = notification
    self.userInfoJSON = userInfoJSON
    self.attribution = attribution
  }

  /// The original `userInfo`, decoded from `userInfoJSON`; `[:]` when absent or undecodable. Never traps.
  public func userInfo() -> [AnyHashable: Any] {
    UserInfoJSON.decode(userInfoJSON)
  }
}

/// Claims default-action taps on local notices before the payload is used for routing.
public protocol LocalNoticeRouter: Sendable {
  /// True when this router owns the tap. Cheap; no side effects.
  func claims(_ userInfo: [AnyHashable: Any]) -> Bool
  /// Routes a claimed tap. Validates every value itself.
  @MainActor func route(_ userInfo: [AnyHashable: Any])
}

/// JSON copy helpers shared by the delegate and the coordinator.
enum UserInfoJSON {
  /// Sorted-key JSON, or nil when `JSONSerialization.isValidJSONObject` is false. Never traps: the validity check runs
  /// first, so a non-string key, a `Date` or `NaN` gives nil rather than an Objective-C exception.
  static func encode(_ userInfo: [AnyHashable: Any]) -> Data? {
    let object = userInfo as NSDictionary
    guard JSONSerialization.isValidJSONObject(object) else { return nil }
    return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
  }

  /// The dictionary back, or `[:]` on any failure.
  static func decode(_ data: Data?) -> [AnyHashable: Any] {
    guard let data,
          let object = try? JSONSerialization.jsonObject(with: data),
          let dictionary = object as? [String: Any]
    else { return [:] }
    var result: [AnyHashable: Any] = [:]
    for (key, value) in dictionary { result[key] = value }
    return result
  }
}
