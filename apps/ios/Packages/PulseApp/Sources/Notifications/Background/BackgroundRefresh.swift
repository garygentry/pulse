import BackgroundTasks
import Foundation
import PulseKit

/// Keeps one background app refresh request pending while a pairing exists.
@MainActor
final class BackgroundRefresh {
  let scheduler: any BackgroundRefreshScheduler
  let wallClock: @Sendable () -> Date

  init(scheduler: any BackgroundRefreshScheduler, wallClock: @escaping @Sendable () -> Date) {
    self.scheduler = scheduler
    self.wallClock = wallClock
  }

  /// `nil` (no pairing) cancels the pending request. Otherwise submits with
  /// `earliest = max(now, lastRefreshAt + Timing.pushBackgroundRefresh)`, replacing any pending request. A failed
  /// submit is logged and is never a status.
  func submitNext(lastRefreshAt: Date?) {
    guard let lastRefreshAt else {
      scheduler.cancel()
      return
    }
    let earliest = max(wallClock(), lastRefreshAt.addingTimeInterval(Timing.pushBackgroundRefresh.pushSeconds))
    do {
      try scheduler.submit(earliest: earliest)
      PushLog.logger.info("push.bg.submit outcome=\("submitted", privacy: .public)")
    } catch {
      PushLog.logger.error("push.bg.submit outcome=\("failed", privacy: .public)")
    }
  }
}

extension BackgroundRefresh {
  /// Registers the background launch handler for `Bundle.main`'s identifier. Call once, before launch completes. The
  /// handler runs on the main actor.
  nonisolated static func registerLaunchHandler(_ handler: @escaping @MainActor (any BackgroundRefreshTask) -> Void) {
    let identifier = NotificationsPlatform.backgroundTaskIdentifier(bundleID: Bundle.main.bundleIdentifier ?? "pulse")
    let ok = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
      let wrapped = LiveBackgroundRefreshTask(task: task)
      Task { @MainActor in handler(wrapped) }
    }
    if !ok { PushLog.logger.error("push.bg.submit outcome=\("registerFailed", privacy: .public)") }
  }
}

/// Completes its task at most once.
@MainActor
final class BackgroundRun {
  private let task: any BackgroundRefreshTask
  private var done = false
  /// The task has been completed.
  var isDone: Bool { done }

  init(_ task: any BackgroundRefreshTask) { self.task = task }

  func complete(success: Bool) {
    guard !done else { return }
    done = true
    task.setTaskCompleted(success: success)
  }
}
