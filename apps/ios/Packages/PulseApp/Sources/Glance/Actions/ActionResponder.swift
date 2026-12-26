import ConnectionStore
import Foundation
import GlanceCore
import MonitoringCore
import Notifications
import NotificationsCore
import OSLog
import PulseKit
import UIKit  // Only for `LiveBackgroundAssertions`; the one Glance file besides the Live Activity controller allowed it.

/// Why a notification action produced no applied write. Every case is presented as a failure notice; none is silent.
public enum ActionFailure: Sendable, Equatable {
  /// A `WriteOutcome` other than `.applied`/`.alreadyInFlight`, including `.invalid(rule)` and `.notPermitted(.pushOff)`.
  case outcome(WriteOutcome)
  /// Start-up did not finish within `Timing.actionReadinessHold`; nothing was sent.
  case notReady
  /// The payload's alert identity or scope failed validation; nothing was sent.
  case invalidNotification
  /// Silence requested but the payload has no scope (`PushActionScope.Result.ackOnly`); nothing was sent.
  case noScope
}

/// The alert and retry key a failure notice points at.
public struct NoticeTarget: Sendable, Equatable {
  /// Server, validated fingerprint, alert name.
  public var write: AlertWriteTarget
  /// The key detail's Retry reuses.
  public var key: IdempotencyKey

  /// Memberwise.
  public init(write: AlertWriteTarget, key: IdempotencyKey) {
    self.write = write
    self.key = key
  }
}

/// A validated write, ready to send.
struct ActionPlan: Sendable, Equatable {
  /// The action that was chosen.
  let action: GlanceActionID
  /// Where the write goes, and its key.
  let target: NoticeTarget
  /// The write to send.
  let write: AlertWrite
  /// The delivered title, else the alert name, else the fingerprint.
  let alertTitle: String
}

/// The result of the pure preparation step.
enum ActionPreparation: Sendable, Equatable {
  /// Every check passed: send this write once.
  case send(ActionPlan)
  /// Nothing is sent. `target` is nil when no valid server and fingerprint are known (the notice then has no retry
  /// userInfo).
  case fail(ActionFailure, alertTitle: String?, target: NoticeTarget?)
}

/// The `WriteCoordinator` surface the responder uses, for tests.
@MainActor
public protocol ActionWriting: AnyObject {
  /// A deadline `budget` from now on the coordinator's clock.
  func deadline(after budget: Duration) -> WriteDeadline
  /// Sends one write and reports its outcome. Never throws.
  func perform(_ write: AlertWrite, on target: AlertWriteTarget, key: IdempotencyKey, deadline: WriteDeadline,
               origin: WriteOrigin) async -> WriteOutcome
  /// The key to offer for trying again after `outcome`; fresh when the server would answer the sent key with the same
  /// failure.
  func retryKey(after outcome: WriteOutcome, sent key: IdempotencyKey) -> IdempotencyKey
}

extension WriteCoordinator: ActionWriting {}

/// A background-task assertion around one action.
@MainActor public protocol BackgroundAssertion: AnyObject {
  /// Ends the assertion. Calling it again does nothing.
  func end()
}

/// Begins background-task assertions.
@MainActor public protocol BackgroundAssertionProviding: AnyObject {
  /// Begins one named assertion.
  func begin(name: String) -> any BackgroundAssertion
}

/// `UIApplication.shared.beginBackgroundTask(withName:expirationHandler:)`. The expiration handler and `end()` each end
/// the task, and whichever runs second does nothing.
@MainActor public final class LiveBackgroundAssertions: BackgroundAssertionProviding {
  /// Stateless.
  public init() {}

  /// Begins a system background task named `name`.
  public func begin(name: String) -> any BackgroundAssertion {
    let assertion = LiveBackgroundAssertion()
    assertion.start(name: name)
    return assertion
  }
}

/// One system background task, ended exactly once.
@MainActor final class LiveBackgroundAssertion: BackgroundAssertion {
  private var identifier: UIBackgroundTaskIdentifier = .invalid

  func start(name: String) {
    identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
      MainActor.assumeIsolated { self?.end() }
    }
  }

  func end() {
    guard identifier != .invalid else { return }
    let ending = identifier
    identifier = .invalid
    UIApplication.shared.endBackgroundTask(ending)
  }
}

/// Runs the four Glance notification actions: prepares the write from the delivered payload, sends it once, and
/// re-posts the notification in place on success or posts one failure notice otherwise. `userText` is used only for
/// the write and is never logged or stored.
///
/// Concurrency: `@MainActor`; `claims` is `nonisolated` and pure.
@MainActor
public final class ActionResponder: NotificationActionResponder {
  /// Collaborators.
  public struct Dependencies {
    /// Sends the write.
    public var writes: any ActionWriting
    /// Posts the re-post and failure notices.
    public var notices: GlanceNotices
    /// The saved nickname, for copy. Nil when not saved.
    public var serverName: @MainActor (ServerID) -> String?
    /// For "Silenced until {time}": the server's last estate zone, else `EstateClock.utc`.
    public var estateClock: @MainActor (ServerID) -> EstateClock
    /// Keeps the process alive while the write and notice finish.
    public var background: any BackgroundAssertionProviding
    /// The wall clock, for a silence's `endsAt`.
    public var now: @Sendable () -> Date
    /// Mints the operator action's idempotency key.
    public var makeKey: @Sendable () -> IdempotencyKey

    /// Memberwise, with the live wall clock and key source as defaults.
    public init(writes: any ActionWriting, notices: GlanceNotices,
                serverName: @escaping @MainActor (ServerID) -> String?,
                estateClock: @escaping @MainActor (ServerID) -> EstateClock,
                background: any BackgroundAssertionProviding,
                now: @escaping @Sendable () -> Date = { Date() },
                makeKey: @escaping @Sendable () -> IdempotencyKey = { IdempotencyKey.make() }) {
      self.writes = writes
      self.notices = notices
      self.serverName = serverName
      self.estateClock = estateClock
      self.background = background
      self.now = now
      self.makeKey = makeKey
    }
  }

  static let log = Logger.pulse(.glance)

  private let deps: Dependencies

  /// Collaborators are held for the responder's life.
  public init(dependencies: Dependencies) {
    deps = dependencies
  }

  /// True exactly for the four `GlanceActionID` raw values.
  public nonisolated func claims(actionIdentifier: String) -> Bool {
    GlanceActionID(rawValue: actionIdentifier) != nil
  }

  /// Prepares, sends once, reports. Never throws; every path ends in a re-post or a notice, except an action already
  /// in flight, whose first attempt reports.
  public func handle(_ response: CapturedActionResponse) async {
    guard let action = GlanceActionID(rawValue: response.actionIdentifier) else { return }
    let assertion = deps.background.begin(name: "pulse.glance.action")
    defer { assertion.end() }
    Self.log.info(
      "glance.action.received action=\(action.rawValue, privacy: .public) attribution=\(Self.attributionName(response.attribution), privacy: .public)")

    switch Self.prepare(response, action: action, now: deps.now(), makeKey: deps.makeKey) {
    case .fail(.notReady, _, _):
      await deps.notices.postNotReady(response, action: action)
      logOutcome(action, Self.failureName(.notReady))
    case .fail(let failure, let title, let target):
      await deps.notices.postFailure(failure, action: action, alertTitle: title,
                                     serverName: target.flatMap { deps.serverName($0.write.server) }, target: target)
      logOutcome(action, Self.failureName(failure))
    case .send(let plan):
      let elapsed = response.receivedAt.duration(to: .now)
      let deadline = deps.writes.deadline(after: max(.zero, GlanceTiming.writeDeadline - elapsed))
      let outcome = await deps.writes.perform(plan.write, on: plan.target.write, key: plan.target.key,
                                              deadline: deadline, origin: .notificationAction)
      logOutcome(action, WriteCoordinator.outcomeName(outcome))
      switch outcome {
      case .applied:
        await deps.notices.repostApplied(response, plan: plan, clock: deps.estateClock(plan.target.write.server))
      case .alreadyInFlight:
        return
      case .timedOut, .unreachable, .refused, .notPermitted, .failed, .invalid:
        let key = deps.writes.retryKey(after: outcome, sent: plan.target.key)
        await deps.notices.postFailure(.outcome(outcome), action: action, alertTitle: plan.alertTitle,
                                       serverName: deps.serverName(plan.target.write.server),
                                       target: NoticeTarget(write: plan.target.write, key: key))
      }
    }
  }

  private func logOutcome(_ action: GlanceActionID, _ name: String) {
    Self.log.notice(
      "glance.action.outcome action=\(action.rawValue, privacy: .public) outcome=\(name, privacy: .public)")
  }

  /// Rules that mean the payload's alert identity or scope is wrong, not the operator's input.
  static let scopeRules: Set<MutationValidator.Rule> = [
    .fingerprint, .matchersCount, .matcherName, .matcherValue, .alertnameRequired, .alertnameMismatch,
    .duplicateMatcher,
  ]

  /// Pure preparation: attribution, payload identity and scope, one key, then the write and its validation.
  static func prepare(_ response: CapturedActionResponse, action: GlanceActionID, now: Date,
                      makeKey: () -> IdempotencyKey) -> ActionPreparation {
    let title = response.notification.title
    guard let attribution = response.attribution else { return .fail(.notReady, alertTitle: title, target: nil) }
    let server: ServerID
    switch attribution {
    case .pushOff, .formerServer:
      return .fail(.outcome(.notPermitted(.pushOff)), alertTitle: title, target: nil)
    case .pushServer(let key):
      server = ServerID(raw: key.raw)
    }
    guard response.notification.kind == .alert, response.notification.status == .firing,
          case .alert(let fingerprint) = response.notification.destination
    else { return .fail(.invalidNotification, alertTitle: title, target: nil) }
    guard let info = GlancePayloadReader.alertInfo(response.userInfoJSON) else {
      return .fail(.invalidNotification, alertTitle: title, target: nil)
    }
    let scope = PushActionScope.validate(fingerprint: info.fingerprint, name: info.name, scope: info.scope)
    let alertName: String?
    switch scope {
    case .invalid:
      return .fail(.invalidNotification, alertTitle: title, target: nil)
    case .silenceable(let fp, let name, _):
      guard fp.unicodeScalars.elementsEqual(fingerprint.unicodeScalars) else {
        return .fail(.invalidNotification, alertTitle: title, target: nil)
      }
      alertName = name
    case .ackOnly(let fp):
      guard fp.unicodeScalars.elementsEqual(fingerprint.unicodeScalars) else {
        return .fail(.invalidNotification, alertTitle: title, target: nil)
      }
      alertName = nil
    }

    let key = makeKey()
    let target = NoticeTarget(write: AlertWriteTarget(server: server, fingerprint: fingerprint, alertName: alertName),
                              key: key)
    let alertTitle = title ?? alertName ?? fingerprint

    let write: AlertWrite
    if let duration = action.silenceDuration {
      guard case .silenceable(_, _, let matchers) = scope else {
        return .fail(.noScope, alertTitle: alertTitle, target: target)
      }
      let (seconds, attoseconds) = duration.components
      let endsAt = now.addingTimeInterval(TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18)
      write = MutationValidator.normalized(
        .silence(matchers: matchers, endsAt: endsAt, rationale: response.userText ?? ""))
    } else {
      write = .ack(note: nil)
    }

    let rules = MutationValidator.validate(write, fingerprint: fingerprint, alertName: alertName, now: now)
    if let failure = verdict(rules) { return .fail(failure, alertTitle: alertTitle, target: target) }
    return .send(ActionPlan(action: action, target: target, write: write, alertTitle: alertTitle))
  }

  /// The failure for a write's validation rules: nil when there are none, `.invalidNotification` when any concerns the
  /// payload's identity or scope, otherwise `.invalid` naming the first rule. `PushActionScope` already checks the
  /// scope and the fingerprint, and the fixed durations always give a valid window, so in practice only rationale
  /// rules reach here; the rest are kept as a backstop.
  static func verdict(_ rules: [MutationValidator.Rule]) -> ActionFailure? {
    guard let first = rules.first else { return nil }
    if rules.contains(where: scopeRules.contains) { return .invalidNotification }
    return .outcome(.invalid(first))
  }

  /// A value-free attribution name for logs.
  static func attributionName(_ attribution: PushAttribution?) -> String {
    switch attribution {
    case .pushServer: "pushServer"
    case .formerServer: "formerServer"
    case .pushOff: "pushOff"
    case nil: "unattributed"
    }
  }

  /// A value-free failure name for logs.
  static func failureName(_ failure: ActionFailure) -> String {
    switch failure {
    case .outcome(let outcome): WriteCoordinator.outcomeName(outcome)
    case .notReady: "notReady"
    case .invalidNotification: "invalidNotification"
    case .noScope: "noScope"
    }
  }
}
