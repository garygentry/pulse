import Foundation
import NotificationsCore
import OSLog
import PulseKit
import Synchronization

/// Calls a completion handler at most once, from any thread.
final class CompletionOnce: Sendable {
  private let handler: Mutex<(@Sendable () -> Void)?>

  init(_ handler: @escaping @Sendable () -> Void) {
    self.handler = Mutex(handler)
  }

  /// Calls the handler if not yet called. Returns true when this call fired it.
  @discardableResult func fire() -> Bool {
    let taken = handler.withLock { value -> (@Sendable () -> Void)? in
      let current = value
      value = nil
      return current
    }
    guard let taken else { return false }
    taken()
    return true
  }
}

/// Holds action responses until a responder can take them, and calls the system completion handler when the responder
/// finishes or `completionCap` passes, whichever is first.
///
/// Concurrency: `@MainActor`. The delegate hands over on the main thread (same hop as the tap sink); the cap timer is a
/// `Task` sleeping on the injected clock.
@MainActor
final class ActionResponseGate {
  typealias Fallback = @MainActor (CapturedResponse) -> Void

  /// Snapshot of the coordinator's responders, replaced on every registration.
  private(set) var responders: [any NotificationActionResponder] = []
  private(set) var isReady = false
  /// Asked when an action arrives before readiness.
  var requestAppStart: (@MainActor () -> Void)?

  private var attribute: (@MainActor (Date) -> PushAttribution)?
  private(set) var readyWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
  private let clock: any Clock<Duration>
  private let readinessHold: Duration
  private let completionCap: Duration
  private let fallback: Fallback

  /// - Parameter fallback: today's path for an unclaimed action: the tap buffer's `receive`.
  init(clock: any Clock<Duration>, readinessHold: Duration = Timing.actionReadinessHold,
       completionCap: Duration = Timing.actionCompletionCap, fallback: @escaping Fallback) {
    self.clock = clock
    self.readinessHold = readinessHold
    self.completionCap = completionCap
    self.fallback = fallback
  }

  func setResponders(_ responders: [any NotificationActionResponder]) {
    self.responders = responders
  }

  /// Called at the end of `deliveryDidStart`. Idempotent; resumes every waiter.
  func markReady(attribute: @escaping @MainActor (Date) -> PushAttribution) {
    self.attribute = attribute
    isReady = true
    let waiters = readyWaiters
    readyWaiters = [:]
    for waiter in waiters.values { waiter.resume() }
  }

  /// Takes one action response and its completion handler. Calls `completion` exactly once, at the latest
  /// `completionCap` after submission.
  func submit(_ pending: PendingAction, completion: @escaping @Sendable () -> Void) {
    let action = Self.logName(pending.actionIdentifier)
    if isReady, claimer(for: pending) == nil {
      completion()
      PushLog.logger.notice("push.action.unclaimed action=\(action, privacy: .public)")
      fallback(pending.tapResponse)
      return
    }
    PushLog.logger.info("push.action.deferred action=\(action, privacy: .public)")
    let once = CompletionOnce(completion)
    let clock = clock, cap = completionCap
    let capTask = Task {
      do { try await clock.sleep(for: cap) } catch { return }
      if once.fire() {
        PushLog.logger.error("push.action.capExpired action=\(action, privacy: .public)")
      }
    }
    Task { @MainActor in
      await self.run(pending, once)
      capTask.cancel()
    }
  }

  private func run(_ pending: PendingAction, _ once: CompletionOnce) async {
    if !isReady {
      requestAppStart?()
      await waitUntilReady(atMost: readinessHold)
    }
    guard let responder = claimer(for: pending) else {
      once.fire()
      let action = Self.logName(pending.actionIdentifier)
      PushLog.logger.notice("push.action.unclaimed action=\(action, privacy: .public)")
      fallback(pending.tapResponse)
      return
    }
    let attribution = isReady ? attribute?(pending.deliveredAt) : nil
    await responder.handle(pending.captured(attribution: attribution))
    once.fire()
  }

  private func claimer(for pending: PendingAction) -> (any NotificationActionResponder)? {
    responders.first { $0.claims(actionIdentifier: pending.actionIdentifier) }
  }

  /// Returns when `markReady` runs or `hold` passes, whichever is first. Cancelling the caller never hangs: the waiter
  /// is removed and resumed on cancellation.
  func waitUntilReady(atMost hold: Duration) async {
    guard !isReady else { return }
    let clock = clock
    let gate = self
    await withTaskGroup(of: Void.self) { group in
      group.addTask { await gate.waitForReadiness() }
      group.addTask { try? await clock.sleep(for: hold) }
      await group.next()
      group.cancelAll()
    }
  }

  private func waitForReadiness() async {
    let id = UUID()
    await withTaskCancellationHandler {
      await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        if isReady || Task.isCancelled {
          continuation.resume()
        } else {
          readyWaiters[id] = continuation
        }
      }
    } onCancel: {
      Task { @MainActor in self.readyWaiters.removeValue(forKey: id)?.resume() }
    }
  }

  /// A `PULSE_*` identifier is ours and safe to log; anything else is `other`.
  static func logName(_ identifier: String) -> String {
    let isPulse = identifier.hasPrefix("PULSE_") && identifier.count <= 64
      && identifier.unicodeScalars.allSatisfy { ("A"..."Z").contains($0) || ("0"..."9").contains($0) || $0 == "_" }
    return isPulse ? identifier : "other"
  }
}
