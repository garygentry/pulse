import AppShell
import ConnectionStore
import Observation

/// Carries list-route intents from route handlers to section roots, scoped to a server and a time window.
///
/// Concurrency: `@MainActor`. Handlers reach it through `Task { @MainActor in … }`.
///
/// Lifecycle rules:
/// 1. **Same server.** An entry whose `server` equals the current session's server is taken by the section root as
///    soon as the root observes it.
/// 2. **Other server.** An entry for another server survives only the **next** `noteSessionBuilt(server:)`, and only
///    if that call is for the entry's server **and** happens within `MonitoringTiming.routeIntentHold` of `postedAt`.
/// 3. **Anything else drops it.** `noteSessionBuilt` for any other server, the hold expiring, or a newer `post` or
///    `supersede` (for any section) clears every older entry. Latest post wins and clears all older entries.
///
/// Holds only parsed link parameters and an elapsed duration, in memory; never persisted or logged.
@MainActor @Observable
public final class MonitoringRouteInbox {
  /// One pending intent.
  public struct Entry: Sendable, Equatable {
    /// The server the intent was posted for.
    public let server: ServerID
    /// The list-route intent.
    public let intent: RouteIntent
    /// Time since the inbox was created, read from its clock when posted.
    public let postedAt: Duration
  }

  /// The process-wide inbox, on `ContinuousClock()`.
  public static let shared = MonitoringRouteInbox(clock: ContinuousClock())

  /// At most one entry, because each `post` clears all older entries; keyed by section for the roots' observation.
  public private(set) var pending: [AppSection: Entry] = [:]

  /// Time since creation on the injected clock. A `Duration`, so any `Clock<Duration>` works; no wall clock.
  private let elapsed: @Sendable () -> Duration

  /// Test seam: tests pass a `TestClock`.
  init<C: Clock<Duration>>(clock: C) {
    let origin = clock.now
    elapsed = { origin.duration(to: clock.now) }
  }

  /// Records `intent` for `server`, clearing every older entry (rule 3).
  public func post(_ intent: RouteIntent, server: ServerID) {
    pending = [intent.section: Entry(server: server, intent: intent, postedAt: elapsed())]
  }

  /// Clears every entry. Called by the detail handlers, so a list route superseded by a detail route never applies
  /// its intent later.
  public func supersede() {
    if !pending.isEmpty { pending = [:] }   // avoid a spurious observation tick
  }

  /// Drops entries for other servers and entries older than the hold; keeps entries for `server` within the hold,
  /// which then fall under rule 1.
  public func noteSessionBuilt(server: ServerID) {
    let kept = pending.filter { $0.value.server == server && isWithinHold($0.value) }
    if kept.count != pending.count { pending = kept }
  }

  /// Removes and returns the section's intent if its entry is for `server` and within the hold; otherwise `nil`
  /// (and a stale entry is dropped). Consumed once.
  public func take(section: AppSection, server: ServerID) -> RouteIntent? {
    guard let entry = pending[section] else { return nil }
    guard isWithinHold(entry) else {
      pending[section] = nil          // stale: drop
      return nil
    }
    guard entry.server == server else { return nil }   // another server's entry keeps waiting (rule 2)
    pending[section] = nil            // consumed once
    return entry.intent
  }

  /// `elapsed() - postedAt <= MonitoringTiming.routeIntentHold`. Exactly the hold is still within it.
  private func isWithinHold(_ entry: Entry) -> Bool {
    elapsed() - entry.postedAt <= MonitoringTiming.routeIntentHold
  }
}
