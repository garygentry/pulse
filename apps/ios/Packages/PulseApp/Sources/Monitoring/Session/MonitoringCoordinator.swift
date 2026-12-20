import ConnectionStore
import Foundation
import Observation
import PulseKit

/// Owns the one session for the active server. Created once by `MonitoringModule.install`.
///
/// The session's lifetime belongs here, never to a view task: a host's `.task` only asks the coordinator to follow the
/// active server, and a repeated request for the same server is a no-op.
///
/// Concurrency: `@MainActor @Observable`.
@MainActor @Observable
public final class MonitoringCoordinator {
  /// The current session, or `nil` with no active server.
  public private(set) var session: MonitoringSession?
  /// The view preferences, shared by every session (grouping and sort apply to all servers).
  public let preferences: ViewPreferences
  /// Adds controls to alert detail. Set once by the app's composition; nil means alert detail is read-only.
  public var alertDetailAccessory: (any AlertDetailAccessoryProvider)? = nil

  @ObservationIgnored let context: any MonitoringStoreContext
  @ObservationIgnored let readerResolver: ReaderResolver
  @ObservationIgnored let clock: any Clock<Duration>
  @ObservationIgnored let wallClock: @Sendable () -> Date
  @ObservationIgnored let inbox: MonitoringRouteInbox
  @ObservationIgnored let foreground = ForegroundObserver()

  #if DEBUG
  /// Debug only: seeds each new session's Timeline as paused this far in the past.
  @ObservationIgnored var debugTimelinePausedOffset: Duration?
  #endif

  /// Production: reads through `store.client` (resolved per fetch), on `ContinuousClock()`, the shared route inbox
  /// and preferences over `UserDefaults.standard`.
  public convenience init(store: ConnectionStore) {
    self.init(context: store, readerResolver: { [weak store] in store?.client }, inbox: .shared,
              preferences: ViewPreferences(defaults: .standard))
  }

  /// Test seam.
  init(context: any MonitoringStoreContext, readerResolver: @escaping ReaderResolver,
       clock: any Clock<Duration> = ContinuousClock(), wallClock: @escaping @Sendable () -> Date = { Date() },
       inbox: MonitoringRouteInbox = .shared, preferences: ViewPreferences = ViewPreferences(defaults: .standard)) {
    self.context = context
    self.readerResolver = readerResolver
    self.clock = clock
    self.wallClock = wallClock
    self.inbox = inbox
    self.preferences = preferences
  }

  /// Follows the active server. Idempotent: the same server (or still none) changes nothing. Otherwise (1) cancels the
  /// current session, (2) discards it, (3) builds a session for the active server, carrying only the visible section,
  /// and (4) tells the route inbox a session was built.
  public func activeServerChanged() async {
    let active = context.active
    if session?.server.id == active?.id { return }
    let carriedSection = session?.visibleSection
    session?.cancel()
    session = nil
    guard let active else { return }
    let new = MonitoringSession(server: active, context: context, readerResolver: readerResolver, clock: clock,
                                wallClock: wallClock, backgrounded: foreground.isBackgrounded)
    #if DEBUG
    if let offset = debugTimelinePausedOffset {
      new.timelinePausedAt = wallClock().addingTimeInterval(-TimeInterval(offset.components.seconds))
    }
    #endif
    new.visibleSection = carriedSection
    session = new
    inbox.noteSessionBuilt(server: active.id)
  }

  /// The scene became active: resumes the session's live work (the first activation after launch is a no-op).
  public func sceneBecameActive() { foreground.becameActive(session) }

  /// The scene entered the background: pauses the session's live work, keeping every value.
  public func sceneEnteredBackground() { foreground.enteredBackground(session) }
}
