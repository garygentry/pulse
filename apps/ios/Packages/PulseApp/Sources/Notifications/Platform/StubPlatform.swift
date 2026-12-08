#if DEBUG
import Foundation
import NotificationsCore
import PulseKit
import Synchronization
@preconcurrency import UserNotifications

/// Stubs permission. With `forwarding` set, passes `setCategories`, `removeAllDelivered`, `setBadgeCount` and `add`
/// to that client so delivery and the badge stay real in UI tests. Without `forwarding`, records them (unit tests).
public final class StubNotificationCenterClient: NotificationCenterClient {
  /// The recorded calls.
  public struct Calls: Sendable, Equatable {
    public var authorizationRequests = 0
    public var categoryIDs: [Set<String>] = []
    public var removeAllDelivered = 0
    public var badgeValues: [Int] = []
    public var addedIdentifiers: [String] = []
    public init() {}
  }

  private struct State {
    var permission: PermissionSnapshot
    var calls = Calls()
  }

  private let state: Mutex<State>
  private let grantsWhenAsked: Bool
  private let forwarding: (any NotificationCenterClient)?

  /// `requestAuthorization` from `.notDetermined` becomes `.authorized` (all enabled) when `grantsWhenAsked`,
  /// otherwise `.denied`; it returns that result. From any other state, it returns the current authorisation.
  public init(permission: PermissionSnapshot, grantsWhenAsked: Bool = true,
              forwarding: (any NotificationCenterClient)? = nil) {
    self.state = Mutex(State(permission: permission))
    self.grantsWhenAsked = grantsWhenAsked
    self.forwarding = forwarding
  }

  public var calls: Calls { state.withLock { $0.calls } }

  /// Tests change permission between activations.
  public func setPermission(_ snapshot: PermissionSnapshot) { state.withLock { $0.permission = snapshot } }

  public func requestAuthorization(_ options: UNAuthorizationOptions) async throws -> Bool {
    let granted = grantsWhenAsked
    let authorization = state.withLock { s -> PermissionSnapshot.Authorization in
      s.calls.authorizationRequests += 1
      if s.permission.authorization == .notDetermined {
        if granted {
          s.permission = .grantedForStub
        } else {
          s.permission.authorization = .denied
        }
      }
      return s.permission.authorization
    }
    switch authorization {
    case .authorized, .provisional, .ephemeral: return true
    case .notDetermined, .denied: return false
    }
  }

  public func notificationSettings() async -> PermissionSnapshot { state.withLock { $0.permission } }

  public func setCategories(_ categories: Set<UNNotificationCategory>) {
    if let forwarding { return forwarding.setCategories(categories) }
    let ids = Set(categories.map(\.identifier))
    state.withLock { $0.calls.categoryIDs.append(ids) }
  }

  public func removeAllDelivered() {
    if let forwarding { return forwarding.removeAllDelivered() }
    state.withLock { $0.calls.removeAllDelivered += 1 }
  }

  public func setBadgeCount(_ count: Int) async throws {
    if let forwarding { return try await forwarding.setBadgeCount(count) }
    state.withLock { $0.calls.badgeValues.append(count) }
  }

  public func add(_ request: UNNotificationRequest) async throws {
    if let forwarding { return try await forwarding.add(request) }
    let identifier = request.identifier
    state.withLock { $0.calls.addedIdentifiers.append(identifier) }
  }
}

/// The error a `StubRemoteRegistrar` without a token reports to its sink.
public struct StubAPNsUnavailable: Error, Sendable {}

/// On `register()`: delivers `token` to the attached sink, or calls `didFailAPNs` when `token == nil`, after `delay`.
public final class StubRemoteRegistrar: RemoteRegistrar {
  /// Held weakly and touched only on the main actor.
  @MainActor private weak var sink: (any APNsTokenSink)?
  private let count = Mutex(0)
  private let token: Data?
  private let delay: Duration

  public init(token: Data?, delay: Duration = .zero) {
    self.token = token
    self.delay = delay
  }

  /// The token this stub delivers, or `nil` when it reports a failure.
  public var deliveredToken: Data? { token }

  @MainActor public func attach(sink: any APNsTokenSink) { self.sink = sink }

  @MainActor public func register() {
    count.withLock { $0 += 1 }
    let token = token
    let delay = delay
    Task { @MainActor [weak self] in
      if delay > .zero { try? await Task.sleep(for: delay) }
      guard let sink = self?.sink else { return }
      if let token {
        sink.didReceiveAPNsToken(token)
      } else {
        sink.didFailAPNs(StubAPNsUnavailable())
      }
    }
  }

  public var registerCount: Int { count.withLock { $0 } }
}

/// Records submits and cancels; `failSubmit` makes `submit` throw.
public final class StubBackgroundScheduler: BackgroundRefreshScheduler {
  /// The error `submit` throws when `failSubmit` is set.
  public struct SubmitFailed: Error, Sendable {}

  private struct State {
    var submits: [Date] = []
    var cancels = 0
  }

  private let state = Mutex(State())
  private let failSubmit: Bool

  public init(failSubmit: Bool = false) { self.failSubmit = failSubmit }

  public func submit(earliest: Date) throws {
    if failSubmit { throw SubmitFailed() }
    state.withLock { $0.submits.append(earliest) }
  }

  public func cancel() { state.withLock { $0.cancels += 1 } }

  public var submits: [Date] { state.withLock { $0.submits } }
  public var cancels: Int { state.withLock { $0.cancels } }
}

/// Records completions; `expire()` fires the stored expiration handler.
public final class StubBackgroundTask: BackgroundRefreshTask {
  private struct State {
    var handler: (@Sendable () -> Void)?
    var completions: [Bool] = []
  }

  private let state = Mutex(State())

  public init() {}

  public func setExpirationHandler(_ handler: @escaping @Sendable () -> Void) {
    state.withLock { $0.handler = handler }
  }

  public func setTaskCompleted(success: Bool) { state.withLock { $0.completions.append(success) } }

  public func expire() {
    let handler = state.withLock { $0.handler }
    handler?()
  }

  public var completions: [Bool] { state.withLock { $0.completions } }
}

/// Fixed device facts.
public struct StubDeviceInfo: DeviceInfo {
  public var model = "iPhone"
  public var notificationSettingsURL: URL? = URL(string: "app-settings:")
  public init() {}
}

/// Builders for a fully stubbed platform.
public enum StubPlatform {
  /// The all-zero 32-byte placeholder token.
  public static let placeholderToken = Data(repeating: 0, count: 32)

  /// A full stub platform for unit tests. `suiteName` isolates UserDefaults; remove the suite in teardown.
  public static func make(
    center: StubNotificationCenterClient = .init(permission: .grantedForStub),
    registrar: StubRemoteRegistrar = .init(token: placeholderToken),
    scheduler: StubBackgroundScheduler = .init(), deviceInfo: StubDeviceInfo = .init(),
    clock: any Clock<Duration> = ContinuousClock(), wallClock: @escaping @Sendable () -> Date = { Date() },
    suiteName: String = "pulse.notifications.stub", environment: PushEnvironment = .sandbox
  ) -> NotificationsPlatform {
    NotificationsPlatform(
      center: center, registrar: registrar, scheduler: scheduler, deviceInfo: deviceInfo, clock: clock,
      wallClock: wallClock, defaults: { UserDefaults(suiteName: suiteName) ?? .standard },
      environment: environment,
      backgroundTaskIdentifier: NotificationsPlatform.backgroundTaskIdentifier(bundleID: "pulse.stub"))
  }
}

extension PermissionSnapshot {
  /// Authorized, every setting enabled.
  public static let grantedForStub = PermissionSnapshot(
    authorization: .authorized, lockScreen: .enabled, notificationCenter: .enabled, alertStyle: .enabled,
    timeSensitive: .enabled)
}

extension NotificationsPlatform {
  /// The Debug launch-argument wiring. Returns `live` with the APNs registrar and/or the permission replaced; the
  /// scheduler, device info, clocks, defaults and environment stay as `live` has them. Takes only primitives, so the
  /// app target's thin bridge maps its launch arguments onto it without either module importing the other.
  /// `startDelay` sets `debugStartDelay`, which `start()` sleeps for before it marks readiness.
  public static func debugStubbed(apnsToken: Data?, permission: PermissionSnapshot?, grantsWhenAsked: Bool,
                                  startDelay: Duration?, live: NotificationsPlatform) -> NotificationsPlatform {
    var platform = live
    platform.debugStartDelay = startDelay
    if let apnsToken { platform.registrar = StubRemoteRegistrar(token: apnsToken) }
    if let permission {
      // Forwarding keeps delivery, the badge and removeAllDelivered real for UI tests.
      platform.center = StubNotificationCenterClient(permission: permission, grantsWhenAsked: grantsWhenAsked,
                                                     forwarding: live.center)
    }
    return platform
  }
}
#endif
