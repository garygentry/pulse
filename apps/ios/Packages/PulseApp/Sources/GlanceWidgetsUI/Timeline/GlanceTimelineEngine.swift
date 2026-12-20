import Foundation
import GlanceCore
import OSLog
import PulseKit
import Synchronization
import WidgetKit

/// The widget's refresh algorithm. Pure apart from the injected file access, fetcher, gate and recorder; `now` is
/// always passed in. The extension builds the live engine.
public struct GlanceTimelineEngine: Sendable {
  public let kind: GlanceWidgetKind
  public let files: GlanceGroupFiles?
  public let fetcher: any WidgetFetching
  public let gate: WidgetFetchGate
  public let recorder: any WidgetRefreshRecording
  /// The fetch timeout; `GlanceTiming.widgetFetchTimeout` outside tests.
  let fetchTimeout: Duration

  private static let log = Logger.pulse(.glance)

  /// An engine over the given collaborators.
  public init(kind: GlanceWidgetKind, files: GlanceGroupFiles?, fetcher: any WidgetFetching, gate: WidgetFetchGate,
              recorder: any WidgetRefreshRecording) {
    self.init(kind: kind, files: files, fetcher: fetcher, gate: gate, recorder: recorder,
              fetchTimeout: GlanceTiming.widgetFetchTimeout)
  }

  /// Test seam: a shorter fetch timeout.
  init(kind: GlanceWidgetKind, files: GlanceGroupFiles?, fetcher: any WidgetFetching, gate: WidgetFetchGate,
       recorder: any WidgetRefreshRecording, fetchTimeout: Duration) {
    self.kind = kind
    self.files = files
    self.fetcher = fetcher
    self.gate = gate
    self.recorder = recorder
    self.fetchTimeout = fetchTimeout
  }

  /// Cache-only entry: reads the mirror and caches and decides. Never fetches, writes or records.
  public func snapshot(selection: WidgetServerSelection?, now: Date) async -> GlanceEntry {
    let context = resolve(selection: selection)
    return context.entry(at: now, snapshot: context.cached?.merged)
  }

  /// The full timeline: at most one fetch, the widget cache write, one refresh record, and up to two entries.
  public func timeline(selection: WidgetServerSelection?, now: Date) async -> Timeline<GlanceEntry> {
    let context = resolve(selection: selection)
    var merged = context.cached?.merged

    if let server = context.server, let mirror = context.mirror {
      merged = await refresh(server: server, mirror: mirror, app: context.cached?.app, merged: merged, now: now)
    }

    let first = context.entry(at: now, snapshot: merged)
    var entries = [first]
    if let fetchedAt = merged?.fetchedAt {
      let staleAt = fetchedAt.addingTimeInterval(Self.seconds(GlanceTiming.staleAfter))
      if staleAt > now {
        entries.append(context.entry(at: staleAt, snapshot: merged))
      }
    }

    let summary = WidgetRefreshRecord.StateSummary(first.state)
    await recorder.record(kind: kind, entry: WidgetRefreshRecord.Entry(
      selection: selection ?? .active, server: context.recordedKey, lastRefreshAt: now, lastState: summary,
      dataFetchedAt: merged?.fetchedAt))

    Self.log.info(
      "glance.widget.timeline.built kind=\(kind.rawValue, privacy: .public) state=\(summary.rawValue, privacy: .public)")
    return Timeline(entries: entries,
                    policy: .after(now.addingTimeInterval(Self.seconds(GlanceTiming.widgetReloadAfter))))
  }

  // MARK: Steps

  /// Steps 1–3: mirror, server resolution, merged snapshot.
  private func resolve(selection: WidgetServerSelection?) -> Context {
    let mirror = files?.readMirror()
    guard let selection else {
      // An invalid configuration never falls back to another server.
      return Context(selection: nil, mirror: mirror, server: nil, recordedKey: nil, pinnedElsewhere: false,
                     cached: nil)
    }
    switch WidgetStateDecider.resolve(selection: selection, mirror: mirror) {
    case .notSetUp:
      return Context(selection: selection, mirror: mirror, server: nil, recordedKey: nil, pinnedElsewhere: false,
                     cached: nil)
    case .serverRemoved(let key):
      return Context(selection: selection, mirror: mirror, server: nil, recordedKey: key, pinnedElsewhere: false,
                     cached: nil)
    case .server(let server, let pinnedNonActive):
      let read = files?.readSnapshots(for: server.id)
      let cached = Cached(app: read?.app, merged: GlanceSnapshot.merged(read?.app, read?.widget))
      return Context(selection: selection, mirror: mirror, server: server, recordedKey: server.id,
                     pinnedElsewhere: pinnedNonActive, cached: cached)
    }
  }

  /// Steps 4–5: throttle, fetch, write the widget cache, publish to followers. Returns the merged snapshot to show.
  private func refresh(server: MirroredServer, mirror: GroupMirror, app: GlanceSnapshot?, merged: GlanceSnapshot?,
                       now: Date) async -> GlanceSnapshot? {
    let key = server.id
    guard GlanceSnapshot.isFetchDue(merged, now: now) else {
      Self.log.debug("glance.widget.fetch.throttled server=\(key.description, privacy: .public)")
      return merged
    }
    if let verdict = server.handshake?.compatibility(client: .current), verdict != .compatible {
      // No request outside the contract; the decider shows `.incompatible`.
      return merged
    }

    switch await gate.begin(key, now: now) {
    case .follower(let published):
      Self.log.debug("glance.widget.fetch.throttled server=\(key.description, privacy: .public)")
      guard let published else { return merged }
      return GlanceSnapshot.merged(app, published)
    case .leader:
      break
    }

    var published: GlanceSnapshot?
    defer {
      let gate = self.gate
      let result = published
      Task { await gate.end(key, result: result) }
    }

    let result = await Self.race(fetcher: fetcher, server: server, mirror: mirror, timeout: fetchTimeout)
    if Task.isCancelled { return merged }

    let written: GlanceSnapshot
    switch result {
    case .success(let overview):
      written = .afterSuccess(server: key, overview: overview, at: now, writer: .widget)
    case .failure(let error):
      written = .afterFailure(server: key, previous: merged, error: error, at: now, writer: .widget)
    }
    if let files {
      do {
        try files.writeWidgetSnapshot(written)
      } catch {
        Self.log.error("glance.widget.cache.writeFailed server=\(key.description, privacy: .public)")
      }
    }
    published = written
    return GlanceSnapshot.merged(app, written)
  }

  // MARK: Helpers

  /// What steps 1–3 found.
  private struct Context {
    let selection: WidgetServerSelection?
    let mirror: GroupMirror?
    let server: MirroredServer?
    /// The key recorded in the refresh record (includes a removed pinned key).
    let recordedKey: GlanceServerKey?
    let pinnedElsewhere: Bool
    let cached: Cached?

    func entry(at date: Date, snapshot: GlanceSnapshot?) -> GlanceEntry {
      let state: WidgetState = if let selection {
        WidgetStateDecider.decide(selection: selection, mirror: mirror, snapshot: snapshot, now: date)
      } else {
        .serverRemoved
      }
      return GlanceEntry(date: date, state: state, server: server?.id, nickname: server?.nickname,
                         isPinnedElsewhere: pinnedElsewhere)
    }
  }

  private struct Cached {
    let app: GlanceSnapshot?
    let merged: GlanceSnapshot?
  }

  static func seconds(_ duration: Duration) -> TimeInterval {
    let parts = duration.components
    return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
  }

  /// The fetch raced against `timeout`. Expiry or cancellation of the caller gives `.failure(.timeout)` at once,
  /// even when the fetcher ignores cancellation; the losing work is cancelled.
  static func race(fetcher: any WidgetFetching, server: MirroredServer, mirror: GroupMirror,
                   timeout: Duration) async -> Result<OverviewSnapshotV2, GlanceFetchError> {
    let once = ResumeOnce()
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        once.install(continuation)
        let fetch = Task {
          once.resume(await fetcher.overview(for: server, mirror: mirror))
        }
        let timer = Task {
          try? await Task.sleep(for: timeout)
          once.resume(.failure(.timeout))
        }
        once.track([fetch, timer])
      }
    } onCancel: {
      once.resume(.failure(.timeout))
    }
  }
}

/// Resumes one continuation exactly once with the first result, whichever path delivers it.
private final class ResumeOnce: Sendable {
  typealias Value = Result<OverviewSnapshotV2, GlanceFetchError>

  private struct State {
    var continuation: CheckedContinuation<Value, Never>?
    var result: Value?
    var tasks: [Task<Void, Never>] = []
  }

  private let state = Mutex(State())

  func install(_ continuation: CheckedContinuation<Value, Never>) {
    let early: Value? = state.withLock { state in
      if let result = state.result { return result }
      state.continuation = continuation
      return nil
    }
    if let early { continuation.resume(returning: early) }
  }

  func track(_ tasks: [Task<Void, Never>]) {
    let finished = state.withLock { state in
      if state.result != nil { return true }
      state.tasks.append(contentsOf: tasks)
      return false
    }
    if finished { tasks.forEach { $0.cancel() } }
  }

  func resume(_ value: Value) {
    let taken: (CheckedContinuation<Value, Never>?, [Task<Void, Never>])? = state.withLock { state in
      guard state.result == nil else { return nil }
      state.result = value
      defer { state.continuation = nil; state.tasks = [] }
      return (state.continuation, state.tasks)
    }
    guard let taken else { return }
    taken.1.forEach { $0.cancel() }
    taken.0?.resume(returning: value)
  }
}
