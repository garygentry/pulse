import ConnectionStore
import Foundation
import GlanceCore
import GlanceWidgetsUI
import Monitoring
import MonitoringCore
import Observation
import OSLog
import PulseKit
import WidgetKit

// MARK: - Reloading widgets

/// WidgetKit reload calls. Live: `WidgetCenter.shared` and `ControlCenter.shared`. Tests: a recorder.
public protocol WidgetReloading: Sendable {
  /// Reloads the timelines of one widget kind.
  func reloadTimelines(ofKind kind: String)
  /// Reloads one Control Center control kind.
  func reloadControls(ofKind kind: String)
  /// Reloads every widget timeline of the app.
  func reloadAllTimelines()
  /// Reloads every control of the app.
  func reloadAllControls()
}

/// The live reloader: forwards to `WidgetCenter.shared` and `ControlCenter.shared`.
public struct LiveWidgetReloader: WidgetReloading {
  /// Creates the live reloader.
  public init() {}

  public func reloadTimelines(ofKind kind: String) { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
  public func reloadControls(ofKind kind: String) { ControlCenter.shared.reloadControls(ofKind: kind) }
  public func reloadAllTimelines() { WidgetCenter.shared.reloadAllTimelines() }
  public func reloadAllControls() { ControlCenter.shared.reloadAllControls() }
}

/// Coalesces reload requests to at most one reload per kind per `GlanceTiming.appReloadCoalesce` (30 s): a
/// leading-edge reload, then at most one trailing reload at the end of the window, so the last data always reaches the
/// widget within 30 s.
///
/// Concurrency: `@MainActor`.
@MainActor
public final class WidgetReloadCoalescer {
  /// What to reload.
  public enum Scope: Sendable, Equatable {
    /// Every widget and control kind.
    case allKinds
    /// One kind.
    case kind(GlanceWidgetKind)
  }

  /// One kind's window: open from a reload until `appReloadCoalesce` later.
  private struct Window {
    /// Sleeps to the window's end; then reloads if `trailing` and opens a new window, else closes.
    var task: Task<Void, Never>
    /// A request arrived inside the window.
    var trailing: Bool
  }

  private let reloader: any WidgetReloading
  private let clock: any Clock<Duration>
  private var windows: [GlanceWidgetKind: Window] = [:]

  init(reloader: any WidgetReloading, clock: any Clock<Duration> = ContinuousClock()) {
    self.reloader = reloader
    self.clock = clock
  }

  isolated deinit {
    for window in windows.values { window.task.cancel() }
  }

  /// Leading-edge reload per kind, then at most one trailing reload at the end of the window.
  public func request(_ scope: Scope) {
    switch scope {
    case .allKinds: for kind in GlanceWidgetKind.allCases { request(kind) }
    case .kind(let kind): request(kind)
    }
  }

  /// Reloads every timeline and control now and restarts every kind's window (structural changes, removal).
  public func reloadAll() {
    reloader.reloadAllTimelines()
    reloader.reloadAllControls()
    for kind in GlanceWidgetKind.allCases { openWindow(kind) }
  }

  // MARK: Private

  private func request(_ kind: GlanceWidgetKind) {
    if windows[kind] != nil {
      windows[kind]?.trailing = true
      return
    }
    reload(kind)
    openWindow(kind)
  }

  private func reload(_ kind: GlanceWidgetKind) {
    if kind.isControl {
      reloader.reloadControls(ofKind: kind.rawValue)
    } else {
      reloader.reloadTimelines(ofKind: kind.rawValue)
    }
  }

  /// Starts a fresh window for `kind` (the reload that opens it has just happened), replacing any open one.
  private func openWindow(_ kind: GlanceWidgetKind) {
    windows[kind]?.task.cancel()
    let clock = self.clock
    let task = Task { @MainActor [weak self] in
      do { try await clock.sleep(for: GlanceTiming.appReloadCoalesce) } catch { return }
      self?.windowEnded(kind)
    }
    windows[kind] = Window(task: task, trailing: false)
  }

  private func windowEnded(_ kind: GlanceWidgetKind) {
    guard let window = windows[kind] else { return }
    windows[kind] = nil
    guard window.trailing else { return }
    reload(kind)
    openWindow(kind)
  }
}

// MARK: - SnapshotPublisher

/// Writes `cache/app/<key>.json` after every successful overview refresh of the active server's session, and asks
/// WidgetKit to reload, coalesced per kind. It never makes a network request: it reuses the session's own fetch.
///
/// Concurrency: `@MainActor`.
@MainActor
public final class SnapshotPublisher {
  /// One successful overview fetch of the active server's session.
  struct Sample: Equatable, Sendable {
    /// The session's server.
    var server: ServerID
    /// When the fetch was applied (wall clock); new on every successful fetch.
    var receivedAt: Date
    /// The overview value.
    var value: OverviewSnapshotV2
  }

  /// The last app-cache write failure, cleared by a success (diagnostics).
  public private(set) var lastError: GroupFileError?

  /// Successful writes so far (tests).
  private(set) var writeCount = 0

  private let source: @MainActor () -> Sample?
  private let store: ConnectionStore
  private let groupStore: GroupStore?
  private let reloader: WidgetReloadCoalescer
  private var started = false
  private var lastWritten: [ServerID: Date] = [:]
  /// Publishes run one after another, so the same-`receivedAt` check always sees the previous write.
  private var publishTail: Task<Void, Never>?

  private static let log = Logger.pulse(.glance)

  /// Observes `monitoring.session?.overview` (phase and value).
  convenience init(monitoring: MonitoringCoordinator, store: ConnectionStore, groupStore: GroupStore?,
       reloader: WidgetReloadCoalescer) {
    self.init(source: { [weak monitoring] in
      guard let session = monitoring?.session,
            case .loaded(let receivedAt) = session.overview.phase,
            let value = session.overview.value else { return nil }
      return Sample(server: session.server.id, receivedAt: receivedAt, value: value)
    }, store: store, groupStore: groupStore, reloader: reloader)
  }

  /// Test seam: `source` reads observable state; it is re-evaluated whenever what it read changes.
  init(source: @escaping @MainActor () -> Sample?, store: ConnectionStore, groupStore: GroupStore?,
       reloader: WidgetReloadCoalescer) {
    self.source = source
    self.store = store
    self.groupStore = groupStore
    self.reloader = reloader
  }

  /// Arms observation. Idempotent.
  func start() {
    guard !started else { return }
    started = true
    observe()
  }

  /// Waits for every queued publish (tests).
  func settled() async {
    await publishTail?.value
  }

  // MARK: Private

  private func observe() {
    let sample = withObservationTracking {
      source()
    } onChange: { [weak self] in
      Task { @MainActor in self?.observe() }
    }
    guard let sample else { return }
    let previous = publishTail
    publishTail = Task { @MainActor [weak self] in
      await previous?.value
      await self?.publish(sample)
    }
  }

  private func publish(_ sample: Sample) async {
    guard let groupStore else { return }
    let id = sample.server
    if lastWritten[id] == sample.receivedAt { return }
    guard store.server(id) != nil, !store.pendingRemovals.contains(id) else { return }
    let snapshot = GlanceSnapshot(server: GlanceServerKey(id), fetchedAt: sample.receivedAt,
                                  lastAttemptAt: sample.receivedAt, overview: sample.value, lastError: nil,
                                  writer: .app)
    do {
      try await groupStore.writeAppSnapshot(snapshot)
    } catch {
      lastError = error
      Self.log.error("glance.group.write.failed file=\("appCache", privacy: .public) server=\(id, privacy: .public)")
      return
    }
    lastWritten[id] = sample.receivedAt
    lastError = nil
    writeCount += 1
    Self.log.debug("glance.snapshot.written server=\(id, privacy: .public)")
    reloader.request(.allKinds)
  }
}
