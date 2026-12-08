import Foundation
import PulseKit

/// Every system seam the notifications module touches, gathered so tests and Debug wiring can replace them.
public struct NotificationsPlatform: Sendable {
  /// `var`: Debug wiring swaps it for a permission stub.
  public var center: any NotificationCenterClient
  /// `var`: Debug wiring swaps it for a stub token registrar.
  public var registrar: any RemoteRegistrar
  public var scheduler: any BackgroundRefreshScheduler
  public var deviceInfo: any DeviceInfo
  public var clock: any Clock<Duration>
  public var wallClock: @Sendable () -> Date
  public var defaults: @Sendable () -> UserDefaults
  /// Sandbox for Debug builds, production for Release. Never chosen by the operator.
  public var environment: PushEnvironment
  public var backgroundTaskIdentifier: String
  #if DEBUG
  /// Debug-only readiness delay. `nil` in `.live` and in the stub platform; set only by `debugStubbed(…startDelay:…)`.
  /// The coordinator's `start()` sleeps for it on `clock` before it marks readiness, that is ahead of
  /// `markStarted()` and `deliveryDidStart()`, so the tap readiness hold can expire and a pair link can arrive before
  /// readiness.
  public var debugStartDelay: Duration? = nil
  #endif

  public init(center: any NotificationCenterClient, registrar: any RemoteRegistrar,
              scheduler: any BackgroundRefreshScheduler, deviceInfo: any DeviceInfo, clock: any Clock<Duration>,
              wallClock: @escaping @Sendable () -> Date, defaults: @escaping @Sendable () -> UserDefaults,
              environment: PushEnvironment, backgroundTaskIdentifier: String) {
    self.center = center
    self.registrar = registrar
    self.scheduler = scheduler
    self.deviceInfo = deviceInfo
    self.clock = clock
    self.wallClock = wallClock
    self.defaults = defaults
    self.environment = environment
    self.backgroundTaskIdentifier = backgroundTaskIdentifier
  }

  /// The real system seams. Touches UIApplication and BGTaskScheduler, so unit tests never evaluate it.
  @MainActor public static var live: NotificationsPlatform {
    let identifier = backgroundTaskIdentifier(bundleID: Bundle.main.bundleIdentifier ?? "pulse")
    return NotificationsPlatform(
      center: LiveNotificationCenterClient(), registrar: LiveRemoteRegistrar(),
      scheduler: LiveBackgroundRefreshScheduler(identifier: identifier), deviceInfo: LiveDeviceInfo(),
      clock: ContinuousClock(), wallClock: { Date() }, defaults: { .standard },
      environment: buildEnvironment(Bundle.main.object(forInfoDictionaryKey: "PulsePushEnvironment")),
      backgroundTaskIdentifier: identifier)
  }

  /// `"<bundleID>.push-refresh"`; must match `BGTaskSchedulerPermittedIdentifiers` in Info.plist.
  public static func backgroundTaskIdentifier(bundleID: String) -> String { "\(bundleID).push-refresh" }

  /// Pure: any input, including a non-string, maps to a value or `nil` without trapping.
  static func resolveEnvironment(_ raw: Any?) -> PushEnvironment? {
    (raw as? String).flatMap(PushEnvironment.init(rawValue:))
  }

  /// The `PulsePushEnvironment` Info key. Missing or invalid: `assertionFailure` in Debug (then `.sandbox`),
  /// `.production` in Release.
  static func buildEnvironment(_ raw: Any?) -> PushEnvironment {
    if let env = resolveEnvironment(raw) { return env }
    #if DEBUG
    assertionFailure("PulsePushEnvironment missing or invalid in Info.plist")
    return .sandbox
    #else
    return .production
    #endif
  }
}
