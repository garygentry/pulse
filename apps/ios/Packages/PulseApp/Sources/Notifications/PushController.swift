import Foundation
import NotificationsCore

// MARK: - PushLane

/// A FIFO queue of main-actor jobs run strictly one at a time.
///
/// The same pattern as ConnectionStore's internal serial lane: an `AsyncStream` of jobs consumed by one worker task,
/// with a synchronous `enqueue`, so two calls made in sequence on the main actor run in that order. Each job runs as
/// its own task, stored in `current`, so background expiration can cancel the running job without touching the queue.
///
/// Cancellation: once a job starts it runs to the end, even if the task that enqueued it is cancelled. Only
/// `cancelCurrent()` cancels a job, and then only the running one.
@MainActor
final class PushLane {
  typealias Job = @MainActor @Sendable () async -> Void

  private let continuation: AsyncStream<Job>.Continuation
  private var worker: Task<Void, Never>?
  /// The running job.
  private(set) var current: Task<Void, Never>?
  /// Jobs enqueued and not finished, the running one included.
  private(set) var depth = 0

  init() {
    let (stream, continuation) = AsyncStream.makeStream(of: Job.self, bufferingPolicy: .unbounded)
    self.continuation = continuation
    worker = Task { @MainActor [weak self] in
      for await job in stream {
        let task = Task { @MainActor in await job() }
        self?.current = task
        await task.value
        self?.current = nil
        self?.depth -= 1
      }
    }
  }

  isolated deinit {
    continuation.finish()
    worker?.cancel()
  }

  /// Enqueues without waiting. Synchronous, so calls made in sequence on the main actor run in that order.
  func enqueue(_ job: @escaping Job) {
    depth += 1
    if case .terminated = continuation.yield(job) { preconditionFailure("PushLane used after deinit") }
  }

  /// Enqueues `body` and waits for its result. Once the job starts it always runs to the end, even if the caller is
  /// cancelled; the caller still receives the result.
  func run<T: Sendable>(_ body: @escaping @MainActor @Sendable () async -> T) async -> T {
    await withCheckedContinuation { (cont: CheckedContinuation<T, Never>) in
      enqueue { cont.resume(returning: await body()) }
    }
  }

  /// Waits for every job enqueued before this call.
  func drain() async { await run {} }

  /// Cancels the running job (background expiration). Queued jobs are unaffected.
  func cancelCurrent() { current?.cancel() }
}

// MARK: - Ticket

/// The generation a lane job captured at entry. A job whose ticket is no longer current was fenced by a removal.
struct Ticket: Sendable, Equatable { var generation: UInt64 }

// MARK: - RefreshCoalescer

/// At most one registration in flight, plus at most one follow-up.
struct RefreshCoalescer: Sendable, Equatable {
  enum Origin: Sendable { case activation, demand }
  enum Decision: Sendable, Equatable { case enqueue, absorbed, followUp, skipped }

  /// A PUT is executing (between `began` and `finished`).
  private(set) var inFlight = false
  /// A `.refresh` job is enqueued and has not started.
  private(set) var queued = false
  /// The latest reason requested during flight; `nil` means no follow-up.
  private(set) var followUpReason: RefreshReason?

  var followUpNeeded: Bool { followUpReason != nil }
  var isBusy: Bool { inFlight || queued }

  /// Decides what a refresh request does. Activation-origin requests are skipped while anything is in flight or
  /// queued; demand-origin requests become the (single) follow-up during flight, latest reason winning, and are
  /// absorbed by a queued job, which reads the latest values at send time.
  mutating func request(_ reason: RefreshReason, origin: Origin) -> Decision {
    switch origin {
    case .activation:
      if inFlight || queued { return .skipped }
      queued = true
      return .enqueue
    case .demand:
      if inFlight { followUpReason = reason; return .followUp }
      if queued { return .absorbed }
      queued = true
      return .enqueue
    }
  }

  /// The queued `.refresh` job has started.
  mutating func dequeued() { queued = false }
  /// A registration PUT is starting.
  mutating func began() { inFlight = true }

  /// Any outcome, including a drop. Returns the follow-up reason, which is then marked queued; the caller enqueues
  /// exactly one `.refresh(reason)`.
  mutating func finished() -> RefreshReason? {
    inFlight = false
    guard let reason = followUpReason else { return nil }
    followUpReason = nil
    queued = true
    return reason
  }
}

// MARK: - TokenWaiter

/// Waiters for the next APNs token. Resumed by the token callbacks or by the timeout.
@MainActor
final class TokenWaiter {
  private var waiters: [UUID: CheckedContinuation<Data?, Never>] = [:]
  private var timers: [UUID: Task<Void, Never>] = [:]
  private let clock: any Clock<Duration>

  init(clock: any Clock<Duration>) { self.clock = clock }

  /// The number of callers currently waiting.
  var waiterCount: Int { waiters.count }

  /// The token, or `nil` after `limit` or on failure. Each waiter resumes exactly once.
  func wait(_ limit: Duration) async -> Data? {
    let id = UUID()
    return await withCheckedContinuation { cont in
      waiters[id] = cont
      timers[id] = Task { @MainActor [weak self, clock] in
        do { try await clock.sleep(for: limit) } catch { return }
        self?.resume(id, with: nil)
      }
    }
  }

  /// Resumes every current waiter with `token` (`nil` for a registration failure).
  func deliver(_ token: Data?) {
    for id in Array(waiters.keys) { resume(id, with: token) }
  }

  private func resume(_ id: UUID, with token: Data?) {
    timers.removeValue(forKey: id)?.cancel()
    waiters.removeValue(forKey: id)?.resume(returning: token)
  }
}
