import Foundation
import NotificationsCore
import OSLog
import PulseKit
@preconcurrency import UserNotifications

/// The box the app delegate holds before the object graph exists. From the first line of `didFinishLaunching` it owns:
/// - the `NotificationDelegate` (the notification center holds its delegate **weakly**);
/// - the `PendingResponseBuffer`, which holds a cold-launch tap until the coordinator is ready;
/// - the latest APNs callback and background-task launch that arrived before `fill`.
///
/// `AppEnvironment.make()` fills it once with the coordinator. Nothing relies on whether the delegate's launch callback
/// or `fill` runs first.
///
/// Concurrency: `@MainActor`. Only the `Sendable` `CapturedResponse` crosses isolation.
@MainActor
public final class NotificationsEntryPoint {
  /// The process-wide box.
  public static let shared = NotificationsEntryPoint()

  /// Adopted by the coordinator in `fill`; released into the tap router when `start()` finishes.
  public let responses: PendingResponseBuffer
  /// Retained here because `UNUserNotificationCenter.delegate` is weak.
  let delegate: NotificationDelegate
  /// The coordinator, once filled.
  public private(set) var coordinator: NotificationsCoordinator?

  /// Latest only: a token and a failure replace each other.
  private var pendingAPNs: PendingAPNsEvent?
  private var pendingBackgroundTask: (any BackgroundRefreshTask)?

  private let defaults: UserDefaults
  private let setCenterDelegate: @MainActor (NotificationDelegate) -> Void
  private let setLaunchCategories: @MainActor (Set<UNNotificationCategory>) -> Void
  private let registerBackgroundTask: @MainActor (@escaping @MainActor (any BackgroundRefreshTask) -> Void) -> Void
  private let onProgrammerError: @MainActor (String) -> Void

  /// Production: the live notification center, `UserDefaults.standard`, `ContinuousClock`, `Timing.tapReadinessHold`.
  convenience init() {
    self.init(clock: ContinuousClock(), hold: Timing.tapReadinessHold, defaults: .standard,
              setCenterDelegate: { UNUserNotificationCenter.current().delegate = $0 },
              setLaunchCategories: { UNUserNotificationCenter.current().setNotificationCategories($0) },
              registerBackgroundTask: { handler in BackgroundRefresh.registerLaunchHandler(handler) })
  }

  /// Test seam: every platform touch is injected. `onProgrammerError` defaults to `assertionFailure`.
  init(clock: any Clock<Duration>, hold: Duration, defaults: UserDefaults,
       setCenterDelegate: @escaping @MainActor (NotificationDelegate) -> Void,
       setLaunchCategories: @escaping @MainActor (Set<UNNotificationCategory>) -> Void,
       registerBackgroundTask: @escaping @MainActor (@escaping @MainActor (any BackgroundRefreshTask) -> Void) -> Void,
       onProgrammerError: @escaping @MainActor (String) -> Void = { assertionFailure($0) }) {
    let buffer = PendingResponseBuffer(clock: clock, hold: hold)
    self.responses = buffer
    self.delegate = NotificationDelegate(sink: { captured in
      // The system calls the delegate on the main thread: hand the response over at once, so the tap readiness
      // hold starts at the tap, not after whatever launch work is already queued on the main actor.
      if Thread.isMainThread {
        MainActor.assumeIsolated { buffer.receive(captured) }
      } else {
        Task { @MainActor in buffer.receive(captured) }
      }
    })
    self.defaults = defaults
    self.setCenterDelegate = setCenterDelegate
    self.setLaunchCategories = setLaunchCategories
    self.registerBackgroundTask = registerBackgroundTask
    self.onProgrammerError = onProgrammerError
  }

  /// Called once from `didFinishLaunching`, before it returns, in this order: the center delegate (so a cold-launch
  /// tap is not lost); the background launch handler (`BGTaskScheduler` requires it before launch ends); the four
  /// base categories with no actions; `registerForRemoteNotifications` when the epoch log says push was on. No
  /// authorisation check: the token request needs none.
  public func applicationDidFinishLaunching(registerForRemoteNotifications: () -> Void) {
    setCenterDelegate(delegate)
    registerBackgroundTask { [weak self] task in self?.backgroundTaskLaunched(task) }
    setLaunchCategories(CategoryRegistrar.categories(contributors: []))
    if Self.pushWasEnabled(in: defaults) { registerForRemoteNotifications() }
  }

  /// `true` when the persisted epoch log's last entry names a server. Missing or undecodable → `false`, and `start()`
  /// covers it. Never reads the Keychain.
  static func pushWasEnabled(in defaults: UserDefaults) -> Bool {
    guard let data = defaults.data(forKey: PushDefaults.key),
          let record = try? PushRecordCoding.decoder().decode(PushDefaults.self, from: data) else { return false }
    return record.epochs.last?.server != nil
  }

  /// Forwards to the coordinator, or keeps it (latest only) until `fill`. Never logged here.
  public func didReceiveAPNsToken(_ token: Data) {
    if let coordinator { coordinator.didReceiveAPNsToken(token) } else { pendingAPNs = .token(token) }
  }

  /// Forwards to the coordinator, or keeps it (latest only) until `fill`.
  public func didFailAPNs(_ error: any Error) {
    if let coordinator { coordinator.didFailAPNs(error) } else { pendingAPNs = .failure(error) }
  }

  private func backgroundTaskLaunched(_ task: any BackgroundRefreshTask) {
    guard let coordinator else { pendingBackgroundTask = task; return }
    Task { @MainActor in await coordinator.handleBackgroundRefresh(task) }
  }

  /// Called once by the composition root. The same coordinator again is ignored. A different coordinator is a
  /// programmer error: `.fault` `push.entry.refill`, the programmer-error hook, and ignored.
  public func fill(_ coordinator: NotificationsCoordinator) {
    if let existing = self.coordinator {
      if existing !== coordinator {
        PushLog.logger.fault("push.entry.refill")
        onProgrammerError("NotificationsEntryPoint filled twice with different coordinators")
      }
      return
    }
    self.coordinator = coordinator
    coordinator.adopt(responses)
    switch pendingAPNs {
    case .token(let token)?: coordinator.didReceiveAPNsToken(token)
    case .failure(let error)?: coordinator.didFailAPNs(error)
    case nil: break
    }
    pendingAPNs = nil
    if let task = pendingBackgroundTask {
      pendingBackgroundTask = nil
      Task { @MainActor in await coordinator.handleBackgroundRefresh(task) }
    }
  }
}

/// An APNs callback held before the box is filled.
enum PendingAPNsEvent {
  case token(Data)
  case failure(any Error)
}
