import BackgroundTasks
import Foundation

/// Schedules the background app refresh that keeps the push registration fresh.
public protocol BackgroundRefreshScheduler: Sendable {
  func submit(earliest: Date) throws
  func cancel()
}

/// A running background task. A protocol so Debug wiring and tests can adopt it.
public protocol BackgroundRefreshTask: Sendable {
  func setExpirationHandler(_ handler: @escaping @Sendable () -> Void)
  func setTaskCompleted(success: Bool)
}

/// Submits `BGAppRefreshTaskRequest`s for one identifier.
struct LiveBackgroundRefreshScheduler: BackgroundRefreshScheduler {
  let identifier: String
  func submit(earliest: Date) throws {
    let request = BGAppRefreshTaskRequest(identifier: identifier)
    request.earliestBeginDate = earliest
    try BGTaskScheduler.shared.submit(request)
  }
  func cancel() { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier) }
}

/// Wraps a system task. `BGTask`'s methods are documented thread-safe; the wrapper only forwards.
final class LiveBackgroundRefreshTask: BackgroundRefreshTask, @unchecked Sendable {
  let task: BGTask
  init(task: BGTask) { self.task = task }
  func setExpirationHandler(_ handler: @escaping @Sendable () -> Void) { task.expirationHandler = handler }
  func setTaskCompleted(success: Bool) { task.setTaskCompleted(success: success) }
}
