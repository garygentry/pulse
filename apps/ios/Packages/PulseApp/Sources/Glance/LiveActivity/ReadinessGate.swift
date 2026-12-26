import Foundation

/// Opens once and stays open; callers wait for it with a time limit.
///
/// Concurrency: `@MainActor`.
@MainActor
final class ReadinessGate {
  private(set) var isOpen = false
  private var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]

  /// Opens the gate and resumes every waiter. Idempotent.
  func open() {
    isOpen = true
    let resumed = waiters
    waiters = [:]
    for waiter in resumed.values { waiter.resume() }
  }

  /// Returns when the gate opens, `limit` passes or the caller is cancelled, whichever is first; true when open.
  func wait(atMost limit: Duration, clock: any Clock<Duration>) async -> Bool {
    guard !isOpen else { return true }
    await withTaskGroup(of: Void.self) { group in
      group.addTask { await self.waitForOpen() }
      group.addTask { try? await clock.sleep(for: limit) }
      await group.next()
      group.cancelAll()
    }
    return isOpen
  }

  private func waitForOpen() async {
    let id = UUID()
    await withTaskCancellationHandler {
      await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        if isOpen || Task.isCancelled {
          continuation.resume()
        } else {
          waiters[id] = continuation
        }
      }
    } onCancel: {
      Task { @MainActor in self.waiters.removeValue(forKey: id)?.resume() }
    }
  }
}
