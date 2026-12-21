import AppIntents
import Foundation
import OSLog
import PulseKit

/// Unfollows an alert from its Live Activity. Uses the default authentication policy: ending one's own activity
/// reveals nothing.
public struct UnfollowAlertIntent: LiveActivityIntent {
  // AppIntents metadata must be literal and resolve in the main bundle.
  public static let title: LocalizedStringResource = "Unfollow Alert"
  public static let isDiscoverable = false
  private static let log = Logger.pulse(.glance)

  /// The activity's server id. Untrusted.
  @Parameter(title: "Server")
  public var server: String
  /// The activity's alert fingerprint. Untrusted.
  @Parameter(title: "Alert")
  public var fingerprint: String

  public init() {}

  /// An intent for one activity's alert.
  public init(server: String, fingerprint: String) {
    self.server = server
    self.fingerprint = fingerprint
  }

  /// Validates the parameters, waits briefly for the app's handler and hands it the alert. Never throws.
  @MainActor public func perform() async throws -> some IntentResult {
    await Self.run(server: server, fingerprint: fingerprint)
    return .result()
  }

  /// The body of `perform()`; `waitClock` and `slot` (the handler slot read) are test seams.
  @MainActor static func run(server: String, fingerprint: String,
                             waitClock: any Clock<Duration> = ContinuousClock(),
                             slot: @MainActor () -> (@MainActor (LiveActivityAlertRef) async -> Void)? = { GlanceIntentHandlers.unfollow }) async {
    guard let ref = LiveActivityAlertRef(server: server, fingerprint: fingerprint) else {
      log.error("glance.la.intent.invalid intent=\("unfollow", privacy: .public)")
      return
    }
    guard let handler = await GlanceIntentHandlers.waitFor(slot, timeout: GlanceIntentHandlers.installWait,
                                                           clock: waitClock) else {
      log.notice("glance.la.intent.no-handler intent=\("unfollow", privacy: .public)")
      return
    }
    await handler(ref)
  }
}
