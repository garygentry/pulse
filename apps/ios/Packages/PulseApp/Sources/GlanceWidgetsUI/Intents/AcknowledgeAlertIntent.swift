import AppIntents
import Foundation
import OSLog
import PulseKit

/// Acknowledges an alert from its Live Activity. Runs in the app process and works while the device is locked:
/// acknowledging needs no unlock, and the write path gates it again.
public struct AcknowledgeAlertIntent: LiveActivityIntent {
  // AppIntents metadata must be literal and resolve in the main bundle.
  public static let title: LocalizedStringResource = "Acknowledge Alert"
  public static let isDiscoverable = false
  public static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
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

  /// Validates the parameters, waits briefly for the app's handler and hands it the alert. Never throws: every
  /// failure surfaces as a log line here or a notice from the handler.
  @MainActor public func perform() async throws -> some IntentResult {
    await Self.run(server: server, fingerprint: fingerprint, start: ContinuousClock.now)
    return .result()
  }

  /// The body of `perform()`; `waitClock` and `slot` (the handler slot read) are test seams.
  @MainActor static func run(server: String, fingerprint: String, start: ContinuousClock.Instant,
                             waitClock: any Clock<Duration> = ContinuousClock(),
                             slot: @MainActor () -> (@MainActor (LiveActivityAlertRef, ContinuousClock.Instant) async -> Void)? = { GlanceIntentHandlers.acknowledge }) async {
    guard let ref = LiveActivityAlertRef(server: server, fingerprint: fingerprint) else {
      log.error("glance.la.intent.invalid intent=\("acknowledge", privacy: .public)")
      return
    }
    guard let handler = await GlanceIntentHandlers.waitFor(slot, timeout: GlanceIntentHandlers.installWait,
                                                           clock: waitClock) else {
      log.notice("glance.la.intent.no-handler intent=\("acknowledge", privacy: .public)")
      return
    }
    await handler(ref, start)
  }
}
