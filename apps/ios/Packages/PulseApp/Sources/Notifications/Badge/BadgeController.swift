import ConnectionStore
import Foundation
import Monitoring
import NotificationsCore
import Observation
import OSLog
import PulseKit

/// The push server's alerts as the monitoring session sees them. Every member is observable through
/// `MonitoringCoordinator.session` and the session's alerts store.
@MainActor
protocol BadgeAlertsSource: AnyObject {
  /// The server the current monitoring session belongs to.
  var alertsServer: ServerID? { get }
  /// The session's alerts store phase.
  var alertsPhase: ViewStore<AlertsPayload>.Phase? { get }
  /// The session's last applied alerts value.
  var alertsValue: AlertsPayload? { get }
  /// The session's alerts store will refetch on this foreground return, so no separate read is needed.
  var alertsRefetchOnForeground: Bool { get }
}

extension MonitoringCoordinator: BadgeAlertsSource {
  var alertsServer: ServerID? { session?.server.id }
  var alertsPhase: ViewStore<AlertsPayload>.Phase? { session?.alerts.phase }
  var alertsValue: AlertsPayload? { session?.alerts.value }
  var alertsRefetchOnForeground: Bool {
    guard let session else { return false }
    return session.alerts.isStarted && session.visibleSection == .alerts
  }
}

/// Remembers the read time of the last applied badge correction. `PushDefaultsStore` conforms.
@MainActor
protocol BadgeOrderingStore: AnyObject {
  var lastAppliedBadgeReadAt: Date? { get }
  func recordAppliedBadgeRead(at date: Date)
}

/// One alerts read outside monitoring, against a server's base URL. A `Result` rather than typed throws: a
/// typed-throws task closure crashes the compiler.
typealias AlertsReader = @MainActor (URL) async -> Result<AlertsPayload, PulseError>

/// Keeps the app badge equal to the push server's firing count.
///
/// Writers: the monitoring session's alerts refreshes (while the session's server is the push server), at most one
/// separate read per activation, and `clear()`. A correction applies only when its read time is strictly later than
/// the last applied one, and the badge writes are chained so they land in decision order.
@MainActor
final class BadgeController {
  enum Source: String { case session, oneShot, clear }
  /// A stored read time this far in the future is treated as absent (the clock moved back).
  static let clockSkewAllowance: TimeInterval = 300

  private let center: any NotificationCenterClient
  private let alerts: any BadgeAlertsSource
  private let store: any DeliveryStoreView
  /// The push server, observable.
  private let pushServer: @MainActor () -> ServerID?
  private let ordering: any BadgeOrderingStore
  private let readAlerts: AlertsReader
  private let now: @Sendable () -> Date
  private let log = Logger.pulse(.notifications)
  private var started = false
  private var activationPending = false
  private var oneShotUsed = false
  private var oneShot: Task<Void, Never>?
  private var writeChain: Task<Void, Never>?
  private var trackingGeneration: UInt64 = 0

  init(center: any NotificationCenterClient, alerts: any BadgeAlertsSource, store: any DeliveryStoreView,
       pushServer: @escaping @MainActor () -> ServerID?, ordering: any BadgeOrderingStore,
       readAlerts: @escaping AlertsReader, now: @escaping @Sendable () -> Date = { Date() }) {
    self.center = center
    self.alerts = alerts
    self.store = store
    self.pushServer = pushServer
    self.ordering = ordering
    self.readAlerts = readAlerts
    self.now = now
  }

  isolated deinit {
    oneShot?.cancel()
  }

  /// Called once delivery starts. Idempotent. With push off the badge is cleared; an activation that arrived before
  /// this runs now.
  func start() async {
    guard !started else { return }
    started = true
    if pushServer() == nil { await clear() }
    armSessionTracking()
    evaluateSession()
    if activationPending {
      activationPending = false
      runActivation()
    }
  }

  /// The scene became active: allows one separate read for this activation.
  func sceneBecameActive() {
    oneShotUsed = false
    guard started else {
      activationPending = true
      return
    }
    runActivation()
  }

  /// The scene went to the background: a read in flight is cancelled and its result dropped.
  func sceneEnteredBackground() {
    activationPending = false
    oneShot?.cancel()
    oneShot = nil
  }

  /// Cancels a read, records now as the last applied read time (so an older value cannot follow), writes 0 and waits
  /// for every queued write.
  func clear() async {
    oneShot?.cancel()
    oneShot = nil
    ordering.recordAppliedBadgeRead(at: now())
    enqueueWrite(0, source: .clear)
    await writeChain?.value
  }

  /// Tests: waits for the separate read (if any) and every queued badge write.
  func settle() async {
    await oneShot?.value
    await writeChain?.value
  }

  // MARK: - Session correction

  private func armSessionTracking() {
    trackingGeneration &+= 1
    let generation = trackingGeneration
    withObservationTracking {
      _ = pushServer()
      _ = alerts.alertsServer
      _ = alerts.alertsPhase
    } onChange: { [weak self] in
      Task { @MainActor in
        guard let self, self.trackingGeneration == generation else { return }
        self.evaluateSession()
        self.armSessionTracking()
      }
    }
  }

  private func evaluateSession() {
    guard let id = pushServer(), alerts.alertsServer == id,
          case .loaded(let receivedAt)? = alerts.alertsPhase, let value = alerts.alertsValue else { return }
    guard let count = BadgeCount.corrected(from: value) else {
      log.debug("push.badge.correct source=session value=none applied=false")
      return
    }
    apply(count, readAt: receivedAt, source: .session)
  }

  // MARK: - One-shot correction

  private func runActivation() {
    guard !oneShotUsed, let id = pushServer(),
          let server = store.servers.first(where: { $0.id == id }) else { return }
    if alerts.alertsServer == id && alerts.alertsRefetchOnForeground { return }
    oneShotUsed = true
    let readAlerts = readAlerts
    oneShot = Task { [weak self] in
      let result = await readAlerts(server.baseURL)
      guard !Task.isCancelled, let self else { return }
      let receivedAt = self.now()
      guard self.pushServer() == id else {
        self.log.debug("push.badge.correct source=oneShot value=none applied=false")
        return
      }
      if case .success(let payload) = result, let count = BadgeCount.corrected(from: payload) {
        self.apply(count, readAt: receivedAt, source: .oneShot)
      } else {
        // A failed read is logged once by the client; the badge stays as it is.
        self.log.debug("push.badge.correct source=oneShot value=none applied=false")
      }
    }
  }

  // MARK: - Ordering and serial writes

  private func apply(_ count: Int, readAt: Date, source: Source) {
    if let last = effectiveLastApplied(), readAt <= last {
      log.debug("""
        push.badge.correct source=\(source.rawValue, privacy: .public) \
        value=\(count, privacy: .public) applied=false
        """)
      return
    }
    ordering.recordAppliedBadgeRead(at: readAt)
    enqueueWrite(count, source: source)
  }

  private func effectiveLastApplied() -> Date? {
    guard let last = ordering.lastAppliedBadgeReadAt else { return nil }
    return last > now().addingTimeInterval(Self.clockSkewAllowance) ? nil : last
  }

  private func enqueueWrite(_ count: Int, source: Source) {
    let previous = writeChain
    writeChain = Task { [center, log] in
      await previous?.value
      do {
        try await center.setBadgeCount(count)
        log.debug("""
          push.badge.correct source=\(source.rawValue, privacy: .public) \
          value=\(count, privacy: .public) applied=true
          """)
      } catch {
        log.error("""
          push.badge.correct source=\(source.rawValue, privacy: .public) \
          value=\(count, privacy: .public) applied=false
          """)
      }
    }
  }
}
