import ConnectionStore
import Foundation
import MonitoringCore
import Observation
import PulseKit

/// Where a history loader is shown. A `.timeline` loader follows the Timeline range and pause; a `.detail` loader
/// keeps its own range.
enum HistoryScope: String, Sendable {
  case detail, timeline
}

/// What a history loader reads from the session that owns it. Internal so the loader can be tested with a fake host.
@MainActor
protocol HistoryLoaderHost: AnyObject {
  /// The session's server: the reader guard compares its base URL, the apply check its id.
  var server: SavedServer { get }
  /// The store context: active server, connection state and the read-failure log.
  var context: any MonitoringStoreContext { get }
  /// The current reader, resolved on every fetch.
  var readerResolver: ReaderResolver { get }
  /// Sleeping for the periodic refresh and the overloaded wait.
  var sleepClock: any Clock<Duration> { get }
  /// The wall clock for failure entries.
  var wallClock: @Sendable () -> Date { get }
  /// `true` once the session is discarded.
  var isDiscarded: Bool { get }
  /// `true` while the app is in the background.
  var isBackgrounded: Bool { get }
  /// The paused Timeline window end; `nil` is live.
  var timelinePausedAt: Date? { get }
  /// The stable screen id for failure entries and logs.
  var screenID: String { get }
}

/// One chart's data on one screen.
///
/// Concurrency: `@MainActor @Observable`. One request at a time per chart; results apply only when they answer the
/// latest request, for the current range, server and reader. Failures are confined to the chart: they are recorded in
/// the read-failure log and logged, and never change the connection state.
@MainActor @Observable
public final class HistoryLoader {
  /// Chart data by source shape.
  public enum Data: Sendable, Equatable {
    /// A target or estate series.
    case series(HistoryPayload)
    /// Alert intervals.
    case intervals(IntervalHistoryPayload)
    /// Check results for one endpoint.
    case endpoint(EndpointHistoryPayload)
  }

  /// The chart's load phase.
  public enum Phase: Equatable, Sendable {
    /// Not started, fetching, showing data, failed with a classified error, or omitted.
    case idle, loading, loaded, failed(HistoryFailure), omitted
  }

  /// The chart this loader serves.
  public let spec: ChartSpec
  /// The current phase.
  public private(set) var phase: Phase = .idle
  /// The last applied data; kept while a refresh is in flight and across failures.
  public private(set) var data: Data?
  /// The operator's explicit range; `nil` uses `spec.defaultRange`. A change supersedes the request in flight and
  /// fetches at once when visible; the phase is unchanged until the new result.
  public var range: RangeID? {
    didSet {
      guard range != oldValue else { return }
      rangeChanged()
    }
  }

  @ObservationIgnored let scope: HistoryScope
  /// The session owns the loader, so the reference back is weak.
  @ObservationIgnored private weak var host: (any HistoryLoaderHost)?
  @ObservationIgnored private var sequencer = RequestSequencer()
  @ObservationIgnored private var inFlight: Task<Void, Never>?
  @ObservationIgnored private var timer: Task<Void, Never>?
  @ObservationIgnored private var overloadedRetry: Task<Void, Never>?
  @ObservationIgnored private var modelChangedRetried = false
  /// Appear/disappear balance: two screens may share a loader.
  @ObservationIgnored private(set) var visibleCount = 0
  /// Set by `cancel()`; nothing issues or applies afterwards.
  @ObservationIgnored private(set) var isCancelled = false

  /// `true` while at least one screen shows the chart.
  var isVisible: Bool { visibleCount > 0 }
  /// The range requested: the explicit choice, else `spec.defaultRange`.
  var effectiveRange: RangeID? { range ?? spec.defaultRange }
  /// `true` while an overloaded wait is pending (Retry is hidden then).
  var isWaitingForOverload: Bool { overloadedRetry != nil }

  init(spec: ChartSpec, scope: HistoryScope, host: any HistoryLoaderHost) {
    self.spec = spec
    self.scope = scope
    self.host = host
  }

  // MARK: Public

  /// Starts fetching and the 60 s refresh while visible. Balanced by `disappear()`.
  public func appear() {
    guard !isCancelled else { return }
    visibleCount += 1
    guard visibleCount == 1, phase != .omitted else { return }
    fetch()
    startTimerIfAllowed()
  }

  /// Cancels the request in flight, the timer and any overloaded wait when the last screen leaves.
  public func disappear() {
    guard visibleCount > 0 else { return }
    visibleCount -= 1
    guard visibleCount == 0 else { return }
    cancelTasks()
  }

  /// Operator retry: fetches when the failure is retryable and no overloaded wait is pending.
  public func retry() {
    guard case .failed(let failure) = phase, failure.isRetryable, overloadedRetry == nil else { return }
    modelChangedRetried = false
    fetch()
  }

  /// Pull to refresh: fetch now if visible and no overloaded wait is pending, and restart the 60 s timer.
  public func refresh() {
    guard !isCancelled, isVisible, phase != .omitted else { return }
    if overloadedRetry == nil { fetch() }
    timer?.cancel()
    timer = nil
    startTimerIfAllowed()
  }

  // MARK: Lifecycle

  /// Background: cancel every task but keep the visible count.
  func suspend() {
    cancelTasks()
  }

  /// Foreground return: fetch and restart the timer when visible.
  func resumeVisible() {
    guard !isCancelled, isVisible, phase != .omitted else { return }
    fetch()
    startTimerIfAllowed()
  }

  /// Discard: cancel everything; nothing issues or applies again.
  func cancel() {
    isCancelled = true
    visibleCount = 0
    cancelTasks()
  }

  /// The Timeline pause changed. A paused timeline loader stops its timer; on resume it restarts and fetches once.
  func pauseChanged() {
    guard scope == .timeline, !isCancelled else { return }
    if host?.timelinePausedAt != nil {
      timer?.cancel()
      timer = nil
    } else if isVisible, phase != .omitted {
      fetch()
      startTimerIfAllowed()
    }
  }

  private func cancelTasks() {
    inFlight?.cancel()
    inFlight = nil
    timer?.cancel()
    timer = nil
    overloadedRetry?.cancel()
    overloadedRetry = nil
  }

  private func rangeChanged() {
    inFlight?.cancel()
    inFlight = nil
    overloadedRetry?.cancel()
    overloadedRetry = nil
    modelChangedRetried = false
    if isVisible, phase != .omitted { fetch() }
  }

  // MARK: Reading

  /// The read for `source`. Static so the fetch task never captures the loader strongly.
  nonisolated static func read(_ source: ChartSource, _ reader: any MonitoringReader,
                               range: RangeID?) async throws(PulseError) -> Data {
    switch source {
    case .target(let id, let query):
      return .series(try await reader.targetHistory(drilldownID: id, query: .known(query), range: range))
    case .alerts:
      return .intervals(try await reader.alertHistory(range: range))
    case .checks(let endpoint):
      return .endpoint(try await reader.checkHistory(endpoint: endpoint, range: range))
    case .estate(let query):
      return .series(try await reader.estateHistory(.known(query), range: range))
    }
  }

  /// Whether the periodic refresh may fetch now.
  private var mayRefresh: Bool {
    guard !isCancelled, let host, !host.isDiscarded, !host.isBackgrounded, isVisible else { return false }
    guard case .live = host.context.state else { return false }
    if scope == .timeline, host.timelinePausedAt != nil { return false }
    switch phase {
    case .omitted: return false
    case .failed(let failure) where !failure.isRetryable: return false
    default: return overloadedRetry == nil
    }
  }

  /// Starts the 60 s refresh unless it runs already, the app is in the background or the Timeline is paused.
  private func startTimerIfAllowed() {
    guard timer == nil, !isCancelled, let host, !host.isDiscarded, !host.isBackgrounded else { return }
    if scope == .timeline, host.timelinePausedAt != nil { return }
    let clock = host.sleepClock
    timer = Task { @MainActor [weak self] in
      while !Task.isCancelled {
        do { try await clock.sleep(for: MonitoringTiming.historyRefresh) } catch { return }
        guard let self, !Task.isCancelled else { return }
        if self.mayRefresh { self.fetch() }
      }
    }
  }

  // MARK: One fetch

  private func fetch() {
    guard !isCancelled, let host, !host.isDiscarded, !host.isBackgrounded else { return }
    guard host.context.active?.id == host.server.id, host.context.state?.isIncompatible != true,
          let reader = host.readerResolver(),
          reader.baseURL.absoluteString == host.server.baseURL.absoluteString else { return }
    inFlight?.cancel()
    let token = sequencer.issue()
    let readerID = ObjectIdentifier(reader)
    let range = effectiveRange
    if data == nil { phase = .loading }
    let source = spec.source
    // The closure is untyped and converts to `Result` inside: a typed-throws task closure crashes the compiler.
    inFlight = Task { @MainActor [weak self] in
      let result: Result<Data, PulseError>
      do throws(PulseError) {
        result = .success(try await HistoryLoader.read(source, reader, range: range))
      } catch {
        result = .failure(error)
      }
      self?.complete(token: token, readerID: readerID, range: range, result: result)
    }
  }

  /// The apply check: the latest request, newer than what is shown, for the current range, server and reader.
  private func isCurrent(token: RequestSequencer.Token, readerID: ObjectIdentifier, range: RangeID?) -> Bool {
    guard !isCancelled, !Task.isCancelled, let host, !host.isDiscarded else { return false }
    return sequencer.isLatestIssued(token)
      && sequencer.isNewer(token)
      && range == effectiveRange
      && host.context.active?.id == host.server.id
      && host.readerResolver().map(ObjectIdentifier.init) == readerID
  }

  private func complete(token: RequestSequencer.Token, readerID: ObjectIdentifier, range: RangeID?,
                        result: Result<Data, PulseError>) {
    guard isCurrent(token: token, readerID: readerID, range: range) else { return }
    inFlight = nil
    switch result {
    case .success(let new):
      sequencer.markApplied(token)
      if new != data { data = new }
      phase = .loaded
      modelChangedRetried = false
    case .failure(let error):
      failed(error, range: range)
    }
  }

  // MARK: Failures

  private func failed(_ error: PulseError, range: RangeID?) {
    guard let host else { return }
    guard let failure = HistoryFailure.classify(error, offered: spec.offeredRanges, current: range) else { return }
    if failure == .modelChanged, !modelChangedRetried {
      modelChangedRetried = true
      fetch()
      return
    }
    if failure == .omitted {
      phase = .omitted
      timer?.cancel()
      timer = nil
    } else {
      phase = .failed(failure)
    }
    let screen = host.screenID
    host.context.recordReadFailure(.init(source: .history(spec.failureKey), screen: screen, error: error,
                                         at: host.wallClock()), server: host.server.id)
    MonitoringLog.historyFailed(source: spec.failureKey, screen: screen, error: error, failure: failure)
    if case .overloaded(let retryAfter) = failure { scheduleOverloadedRetry(after: retryAfter) }
  }

  private func scheduleOverloadedRetry(after retryAfter: Duration?) {
    overloadedRetry?.cancel()
    overloadedRetry = nil
    guard let clock = host?.sleepClock else { return }
    let wait = max(retryAfter ?? MonitoringTiming.overloadedRetryFloor, MonitoringTiming.overloadedRetryFloor)
    overloadedRetry = Task { @MainActor [weak self] in
      do { try await clock.sleep(for: wait) } catch { return }
      guard let self, !Task.isCancelled else { return }
      self.overloadedRetry = nil
      if self.isVisible { self.fetch() }
    }
  }
}
