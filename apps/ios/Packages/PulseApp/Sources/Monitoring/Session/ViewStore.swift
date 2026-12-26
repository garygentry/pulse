import ConnectionStore
import Foundation
import Observation
import PulseKit

/// The read for one view, resolved against a reader at fetch time.
typealias ViewFetch<Value> = @Sendable (any MonitoringReader) async throws(PulseError) -> Value

/// One current view's data for the active server (`overview`, `alerts`, `estate`, `timeline`).
///
/// Concurrency: `@MainActor @Observable`. Fetching happens in unstructured tasks the store owns, so a caller's
/// cancellation never cancels a request; only `suspend()` and `cancel()` do. Results are applied on the main actor
/// after a three-way check: the response is newer than the last applied one, the session's server is still active,
/// and the reader that answered is still the current one.
@MainActor @Observable
public final class ViewStore<Value: Sendable & Equatable> {
  /// Fetch progress.
  public enum Phase: Equatable, Sendable {
    /// Never started.
    case idle
    /// Started, no value yet.
    case loading
    /// A value was applied at `receivedAt` (wall clock).
    case loaded(receivedAt: Date)
  }

  /// Which view this store reads.
  public let view: ViewKind
  /// The load phase.
  public private(set) var phase: Phase = .idle
  /// The last good value; kept across failures and stream staleness.
  public private(set) var value: Value?
  /// The last failure other than `.cancelled`, cleared on the next applied value.
  public private(set) var lastFailure: PulseError?
  /// `true` after `ensureStarted()` (or a `refresh()` on an unstarted store).
  public private(set) var isStarted = false

  /// The owning session's server: the client guard compares its base URL, the apply check its id.
  @ObservationIgnored let server: SavedServer
  @ObservationIgnored private unowned let context: any MonitoringStoreContext
  @ObservationIgnored private let readerResolver: ReaderResolver
  @ObservationIgnored private let fetchValue: ViewFetch<Value>
  @ObservationIgnored private let wallClock: @Sendable () -> Date
  /// The stable screen id for failure entries and logs; read at failure time.
  @ObservationIgnored private let screen: @MainActor () -> String
  /// Called once per applied changed value, after `value` is set.
  @ObservationIgnored var onApply: (@MainActor (Value) -> Void)?

  /// When the request behind the last applied response was issued (wall clock); nil before the first. A response can
  /// only show what happened before its request reached the server, so this, not the arrival time, tells whether it can
  /// reflect a change.
  @ObservationIgnored public private(set) var requestedAt: Date?

  @ObservationIgnored private var sequencer = RequestSequencer()
  /// Every outstanding fetch task, by token, so `suspend()` and `cancel()` can cancel them.
  @ObservationIgnored private var inFlight: [RequestSequencer.Token: Task<Void, Never>] = [:]
  /// The identity-follow task; `nil` before start, while suspended and after cancel.
  @ObservationIgnored private var followTask: Task<Void, Never>?
  /// The follow loop's current fetch, and whether a yield arrived during it.
  @ObservationIgnored private var followFetch: Task<Void, Never>?
  @ObservationIgnored private var followDirty = false
  /// `true` between `suspend()` and `resume(refetch:)`.
  @ObservationIgnored private(set) var isSuspended = false
  /// Set by `cancel()`; nothing issues or applies afterwards.
  @ObservationIgnored private(set) var isDiscarded = false

  init(view: ViewKind, server: SavedServer, context: any MonitoringStoreContext,
       readerResolver: @escaping ReaderResolver, wallClock: @escaping @Sendable () -> Date,
       screen: @escaping @MainActor () -> String, fetch: @escaping ViewFetch<Value>) {
    self.view = view
    self.server = server
    self.context = context
    self.readerResolver = readerResolver
    self.wallClock = wallClock
    self.screen = screen
    self.fetchValue = fetch
  }

  // MARK: Public

  /// First display: fetch, then follow `identityChanged(view)` for the life of the session. Idempotent.
  public func ensureStarted() {
    guard !isStarted, !isDiscarded else { return }
    isStarted = true
    startFetch()
    startFollowing()
  }

  /// Pull to refresh and foreground return: fetch now; completes when the fetch is applied or dropped. Returns at
  /// once when no fetch may be issued.
  public func refresh() async {
    if !isStarted, !isDiscarded {
      isStarted = true
      startFollowing()
    }
    guard let task = startFetch() else { return }
    await task.value
  }

  // MARK: Lifecycle

  /// Background: cancel the follow task and in-flight fetches; keep value, phase and `isStarted`.
  func suspend() {
    isSuspended = true
    followTask?.cancel()
    followTask = nil
    for task in inFlight.values { task.cancel() }
    inFlight = [:]
    followFetch = nil
    followDirty = false
  }

  /// Foreground: resubscribe if started; fetch now when `refetch`.
  func resume(refetch: Bool) {
    isSuspended = false
    guard isStarted, !isDiscarded else { return }
    startFollowing()
    if refetch { startFetch() }
  }

  /// Discard: as `suspend()`, then nothing may issue or apply again.
  func cancel() {
    isDiscarded = true
    suspend()
  }

  // MARK: Client guard

  /// The reader to issue through, or `nil` when no fetch may be issued now.
  private func issuableReader() -> (any MonitoringReader)? {
    guard !isDiscarded, !isSuspended else { return nil }
    guard context.active?.id == server.id else { return nil }
    guard context.state?.isIncompatible != true else { return nil }
    guard let reader = readerResolver(),
          reader.baseURL.absoluteString == server.baseURL.absoluteString else { return nil }
    return reader
  }

  // MARK: One fetch

  /// Issues one fetch if the guard allows; returns its task, or `nil` if nothing was issued.
  @discardableResult
  private func startFetch() -> Task<Void, Never>? {
    guard let reader = issuableReader() else { return nil }
    let token = sequencer.issue()
    let issuedAt = wallClock()
    let readerID = ObjectIdentifier(reader)
    if phase == .idle { phase = .loading }
    let fetchValue = self.fetchValue
    // The closure is untyped and converts to `Result` inside: a typed-throws task closure crashes the compiler.
    let task = Task { @MainActor [weak self] in
      let result: Result<Value, PulseError>
      do throws(PulseError) {
        result = .success(try await fetchValue(reader))
      } catch {
        result = .failure(error)
      }
      self?.complete(token: token, readerID: readerID, issuedAt: issuedAt, result: result)
    }
    inFlight[token] = task
    return task
  }

  /// The three-way apply check.
  private func isCurrent(token: RequestSequencer.Token, readerID: ObjectIdentifier) -> Bool {
    !isDiscarded
      && sequencer.isNewer(token)
      && context.active?.id == server.id
      && readerResolver().map(ObjectIdentifier.init) == readerID
  }

  private func complete(token: RequestSequencer.Token, readerID: ObjectIdentifier, issuedAt: Date,
                        result: Result<Value, PulseError>) {
    inFlight[token] = nil
    if Task.isCancelled { return }
    switch result {
    case .success(let new):
      guard isCurrent(token: token, readerID: readerID) else { return }
      sequencer.markApplied(token)
      phase = .loaded(receivedAt: wallClock())
      requestedAt = issuedAt
      lastFailure = nil
      guard new != value else { return }
      value = new
      onApply?(new)
    case .failure(.cancelled):
      return
    case .failure(let error):
      guard isCurrent(token: token, readerID: readerID) else { return }
      fail(error)
    }
  }

  /// Keeps value and phase; reports to the connection, records the failure entry and logs it.
  private func fail(_ error: PulseError) {
    lastFailure = error
    let screenID = screen()
    context.reportReadFailure(error, view: view, server: server.id)
    context.recordReadFailure(.init(source: .view(view), screen: screenID, error: error, at: wallClock()),
                              server: server.id)
    MonitoringLog.readFailed(view: view, screen: screenID, error: error)
  }

  // MARK: Following

  /// Subscribes synchronously, so no yield between here and the loop is lost, then follows.
  private func startFollowing() {
    guard followTask == nil, !isDiscarded, !isSuspended else { return }
    let stream = context.identityChanged(view)
    followTask = Task { @MainActor [weak self] in
      for await _ in stream {
        guard let self, !Task.isCancelled else { return }
        self.identityYielded()
      }
    }
  }

  /// A yield during an in-flight follow fetch is remembered, never run concurrently.
  private func identityYielded() {
    if followFetch != nil {
      followDirty = true
      return
    }
    runFollowFetch()
  }

  private func runFollowFetch() {
    followDirty = false
    guard let task = startFetch() else { return }
    followFetch = task
    Task { @MainActor [weak self] in
      await task.value
      guard let self, self.followFetch == task else { return }
      self.followFetch = nil
      if self.followDirty, !self.isDiscarded, self.followTask != nil { self.runFollowFetch() }
    }
  }
}
