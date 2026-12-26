import ConnectionStore
import Foundation
import GlanceCore
import MonitoringCore
import Notifications
import OSLog
import PulseKit
@preconcurrency import UserNotifications

/// The system call that posts a local notification, injectable for tests.
public protocol GlanceNotificationPosting: Sendable {
  /// Adds (or replaces, for the same identifier) one notification request.
  func add(_ request: UNNotificationRequest) async throws
}

/// Posts through `UNUserNotificationCenter.current()`.
public struct LiveNotificationPosting: GlanceNotificationPosting {
  /// Stateless.
  public init() {}

  /// `UNUserNotificationCenter.current().add(request)`.
  public func add(_ request: UNNotificationRequest) async throws {
    try await UNUserNotificationCenter.current().add(request)
  }
}

/// Posts the in-place success re-post and every failure notice, for notification actions and for the Live Activity.
///
/// A failure notice carries the `pulseGlance` userInfo when its alert is known, so a tap opens alert detail with the
/// failed attempt's key ready for Retry. It never carries a `pulse` payload,
/// except when start-up had not finished and the payload is the only way back to the alert. Log lines name only the notice kind and the
/// action identifier, never an alert name, a key or a nickname.
///
/// Concurrency: `@MainActor`.
@MainActor
public final class GlanceNotices: LiveActivityNoticePosting {
  private let posting: any GlanceNotificationPosting
  private let serverName: @MainActor (ServerID) -> String?

  /// Re-posts skipped because the delivered notification had no identifier (test probe).
  private(set) var skippedReposts = 0
  /// Posts whose `add` threw (test probe).
  private(set) var failedPosts = 0

  /// `serverName` returns the saved nickname, or nil when the server is not saved or has none.
  public init(posting: any GlanceNotificationPosting = LiveNotificationPosting(),
              serverName: @escaping @MainActor (ServerID) -> String?) {
    self.posting = posting
    self.serverName = serverName
  }

  /// Replaces the delivered notification with the outcome: same identifier, passive, silent, no actions, same thread
  /// and payload. An empty identifier (malformed debug injection only) skips the re-post.
  func repostApplied(_ response: CapturedActionResponse, plan: ActionPlan, clock: EstateClock) async {
    guard !response.requestIdentifier.isEmpty else {
      skippedReposts += 1
      Self.log.notice("glance.notice.repostSkipped action=\(plan.action.rawValue, privacy: .public)")
      return
    }
    let content = Self.appliedContent(response, plan: plan, clock: clock)
    let request = UNNotificationRequest(identifier: response.requestIdentifier, content: content, trigger: nil)
    await post(request, kind: .applied, action: plan.action.rawValue)
  }

  /// One failure notice. `target` present → the notice carries `GlanceNoticeInfo`; otherwise its userInfo is empty.
  public func postFailure(_ failure: ActionFailure, action: GlanceActionID, alertTitle: String?, serverName: String?,
                          target: NoticeTarget?) async {
    let content = Self.failureContent(failure, action: action, alertTitle: alertTitle, serverName: serverName,
                                      target: target)
    let request = UNNotificationRequest(identifier: Self.failureIdentifier(action: action, target: target),
                                        content: content, trigger: nil)
    await post(request, kind: .failure, action: action.rawValue)
  }

  /// The failure notice for an action that arrived before start-up finished. The server is not known yet, so for a valid
  /// alert the notice carries the delivered payload: a tap then opens the alert like a tap on the notification itself.
  func postNotReady(_ response: CapturedActionResponse, action: GlanceActionID) async {
    let title = response.notification.title
    guard response.notification.kind == .alert, case .alert(let fingerprint) = response.notification.destination else {
      return await postFailure(.notReady, action: action, alertTitle: title, serverName: nil, target: nil)
    }
    let content = Self.failureContent(.notReady, action: action, alertTitle: title, serverName: nil, target: nil)
    content.body = Self.reason(.notReady, serverName: nil, opensAlert: true)
    content.userInfo = response.userInfo()
    let request = UNNotificationRequest(identifier: "pulse.glance.notice.\(fingerprint).\(action.rawValue)",
                                        content: content, trigger: nil)
    await post(request, kind: .failure, action: action.rawValue)
  }

  // MARK: LiveActivityNoticePosting

  /// `.applied` → a passive "Acknowledged by you" notice titled `alertName`; `.alreadyInFlight` → nothing; any other
  /// outcome → a failure notice for Acknowledge pointing at the alert with `retryKey`.
  public func postLiveActivityOutcome(_ outcome: WriteOutcome, server: ServerID, fingerprint: String,
                                      alertName: String, retryKey: IdempotencyKey) async {
    switch outcome {
    case .applied:
      let content = UNMutableNotificationContent()
      content.title = alertName
      content.body = String(localized: GlanceStrings.appliedAcknowledged)
      Self.quiet(content, level: .passive)
      let request = UNNotificationRequest(identifier: "pulse.glance.la.\(fingerprint)", content: content, trigger: nil)
      await post(request, kind: .applied, action: GlanceActionID.ack.rawValue)
    case .alreadyInFlight:
      return
    case .timedOut, .unreachable, .refused, .notPermitted, .failed, .invalid:
      let target = NoticeTarget(write: AlertWriteTarget(server: server, fingerprint: fingerprint, alertName: alertName),
                                key: retryKey)
      await postFailure(.outcome(outcome), action: .ack, alertTitle: alertName, serverName: serverName(server),
                        target: target)
    }
  }

  /// The not-ready failure notice for Acknowledge, pointing at the alert with `retryKey`.
  public func postLiveActivityNotReady(server: ServerID, fingerprint: String, alertName: String?,
                                       retryKey: IdempotencyKey) async {
    let target = NoticeTarget(write: AlertWriteTarget(server: server, fingerprint: fingerprint, alertName: alertName),
                              key: retryKey)
    await postFailure(.notReady, action: .ack, alertTitle: alertName, serverName: serverName(server), target: target)
  }

  /// A passive notice titled `alertName` with the follow failure's copy; no actions, empty userInfo.
  public func postFollowProblem(_ failure: FollowFailure, server: ServerID, fingerprint: String,
                                alertName: String) async {
    let content = UNMutableNotificationContent()
    content.title = alertName
    content.body = String(localized: GlanceStrings.followFailure(failure, server: serverName(server)))
    Self.quiet(content, level: .passive)
    content.userInfo = [:]
    let request = UNNotificationRequest(identifier: "pulse.glance.follow.\(fingerprint)", content: content,
                                        trigger: nil)
    await post(request, kind: .follow, action: "follow")
  }

  // MARK: Pure builders

  /// The re-post content for an applied action.
  static func appliedContent(_ response: CapturedActionResponse, plan: ActionPlan, clock: EstateClock)
    -> UNMutableNotificationContent {
    let content = UNMutableNotificationContent()
    content.title = plan.alertTitle
    switch plan.write {
    case .silence(_, let endsAt, _):
      content.body = String(localized: GlanceStrings.appliedSilenced(until: clock.format(endsAt)))
    case .ack, .removeAck, .expireSilence:
      // Notification actions only send acknowledge and silence.
      content.body = String(localized: GlanceStrings.appliedAcknowledged)
    }
    quiet(content, level: .passive)
    content.threadIdentifier = response.threadIdentifier
    content.userInfo = response.userInfo()
    return content
  }

  /// The failure notice content: the alert as the title, the action as the subtitle, the reason as the body. The alert
  /// has the title to itself because the system cuts a title off, at large text after about twenty characters.
  static func failureContent(_ failure: ActionFailure, action: GlanceActionID, alertTitle: String?,
                             serverName: String?, target: NoticeTarget?) -> UNMutableNotificationContent {
    let content = UNMutableNotificationContent()
    let alert = (alertTitle?.isEmpty == false ? alertTitle : nil) ?? String(localized: GlanceStrings.noticeAlertFallback)
    content.title = alert
    content.subtitle = String(localized: action == .ack ? GlanceStrings.actionAcknowledge : GlanceStrings.actionSilence(action))
    content.body = reason(failure, serverName: serverName, opensAlert: target != nil)
    quiet(content, level: .active)
    content.userInfo = target.map {
      GlanceNoticeInfo(server: GlanceServerKey($0.write.server.raw), fingerprint: $0.write.fingerprint,
                       retryKey: $0.key, action: action.writeKind).userInfo
    } ?? [:]
    return content
  }

  /// `pulse.glance.notice.<fingerprint or none>.<action>`: a repeated failure replaces the last.
  static func failureIdentifier(action: GlanceActionID, target: NoticeTarget?) -> String {
    "pulse.glance.notice.\(target?.write.fingerprint ?? "none").\(action.rawValue)"
  }

  /// The reason text naming why nothing was applied. `opensAlert`: a tap on the notice opens the alert.
  static func reason(_ failure: ActionFailure, serverName: String?, opensAlert: Bool) -> String {
    switch failure {
    case .outcome(let outcome):
      let name = (serverName?.isEmpty == false ? serverName : nil)
        ?? String(localized: GlanceStrings.noticeServerFallback)
      // `.applied`/`.alreadyInFlight` never reach a failure notice; the fallback keeps the body non-empty.
      return WriteOutcomeText.failureText(outcome, server: name)?.text
        ?? String(localized: GlanceStrings.resultRefreshing)
    case .notReady:
      return String(localized: opensAlert ? GlanceStrings.reasonNotReady : GlanceStrings.reasonNotReadyNoAlert)
    case .invalidNotification:
      return String(localized: GlanceStrings.reasonInvalidNotification)
    case .noScope:
      return String(localized: GlanceStrings.reasonNoScope)
    }
  }

  // MARK: Private

  private enum Kind: String {
    case applied, failure, follow
  }

  /// No sound and no actions.
  private static func quiet(_ content: UNMutableNotificationContent, level: UNNotificationInterruptionLevel) {
    content.interruptionLevel = level
    content.sound = nil
    content.categoryIdentifier = ""
  }

  private func post(_ request: UNNotificationRequest, kind: Kind, action: String) async {
    do {
      try await posting.add(request)
      Self.log.info("glance.notice.posted kind=\(kind.rawValue, privacy: .public) action=\(action, privacy: .public)")
    } catch {
      failedPosts += 1
      Self.log.error(
        "glance.notice.postFailed kind=\(kind.rawValue, privacy: .public) action=\(action, privacy: .public)")
    }
  }

  private static let log = Logger.pulse(.glance)
}
