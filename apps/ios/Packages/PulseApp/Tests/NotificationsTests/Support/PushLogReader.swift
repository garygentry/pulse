import Foundation
import OSLog
import PulseKit

/// Reads this process's own `notifications` log entries. Presence checks only: parallel suites may add entries.
enum PushLogReader {
  /// Waits up to 5 s for an entry written since `start` whose message contains `fragment`.
  static func contains(_ fragment: String, since start: Date) async throws -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + .seconds(5)
    repeat {
      let store = try OSLogStore(scope: .currentProcessIdentifier)
      let found = try store.getEntries(at: store.position(date: start))
        .compactMap { $0 as? OSLogEntryLog }
        .contains { $0.category == LogCategory.notifications.rawValue && $0.composedMessage.contains(fragment) }
      if found { return true }
      try await Task.sleep(for: .milliseconds(50))
    } while clock.now < deadline
    return false
  }
}
