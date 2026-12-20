import Foundation
import GlanceCore
import PulseKit

/// An activity's alert, read from untrusted intent parameters.
public struct LiveActivityAlertRef: Sendable, Equatable {
  /// The server the activity belongs to.
  public let server: GlanceServerKey
  /// The alert's fingerprint.
  public let fingerprint: String

  /// Nil unless `server` is a UUID and `fingerprint` passes `PushLimits.isFingerprint`.
  public init?(server: String, fingerprint: String) {
    guard let key = GlanceServerKey(validating: server), PushLimits.isFingerprint(fingerprint) else { return nil }
    self.server = key
    self.fingerprint = fingerprint
  }
}

/// Process-wide slots that the app's Glance install fills. In the widget extension they stay nil, so an intent that
/// runs there never writes.
@MainActor public enum GlanceIntentHandlers {
  /// Acknowledges the alert of a Live Activity; the instant is when the intent's `perform()` started.
  public static var acknowledge: (@MainActor (LiveActivityAlertRef, ContinuousClock.Instant) async -> Void)?
  /// Unfollows the alert of a Live Activity.
  public static var unfollow: (@MainActor (LiveActivityAlertRef) async -> Void)?

  /// How long an intent waits for the app to fill a slot. It counts against the write's deadline.
  public static let installWait: Duration = .seconds(1)
  /// How often `waitFor` re-reads the slot.
  static let pollInterval: Duration = .milliseconds(50)

  /// Polls every 50 ms until `slot` returns a value or `timeout` passes, then returns nil.
  static func waitFor<T>(_ slot: @MainActor () -> T?, timeout: Duration) async -> T? {
    await waitFor(slot, timeout: timeout, clock: ContinuousClock())
  }

  /// `waitFor` on an injected clock (tests).
  static func waitFor<T, C: Clock>(_ slot: @MainActor () -> T?, timeout: Duration, clock: C) async -> T?
  where C.Duration == Duration {
    let deadline = clock.now.advanced(by: timeout)
    while true {
      if let value = slot() { return value }
      let remaining = clock.now.duration(to: deadline)
      if remaining <= .zero { return nil }
      do {
        try await clock.sleep(for: min(pollInterval, remaining))
      } catch {
        return slot()
      }
    }
  }
}
