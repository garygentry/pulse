import Foundation

/// A FIFO queue of async jobs run strictly one at a time.
///
/// An actor alone does not serialise `async` work: at each suspension point inside a method another call can start.
/// `SerialLane` is a job queue consumed by one task, so each job runs to completion before the next starts, in the
/// order jobs were submitted.
///
/// Ordering guarantee: jobs run in the order `run` calls reach their enqueue point. `run` is
/// `nonisolated(nonsending)`, so it runs on the caller's actor and the enqueue happens synchronously before any
/// suspension; two `run` calls made in sequence on the main actor are therefore always run in that sequence.
///
/// Cancellation: a job, once enqueued, always runs to completion, even if the caller's task is cancelled. A mutation
/// is never half-applied. The caller still receives the result.
final class SerialLane: Sendable {
  /// A type-erased job.
  typealias Job = @Sendable () async -> Void

  private let continuation: AsyncStream<Job>.Continuation
  private let worker: Task<Void, Never>

  init() {
    let (stream, continuation) = AsyncStream.makeStream(of: Job.self, bufferingPolicy: .unbounded)
    self.continuation = continuation
    // Detached: inherits no actor, priority or task-locals from whoever first touched the lane.
    self.worker = Task.detached { for await job in stream { await job() } }
  }

  deinit { continuation.finish() }

  /// Enqueues `body` and waits for its result.
  nonisolated(nonsending) func run<T: Sendable, E: Error>(
    _ body: @escaping @Sendable () async throws(E) -> T
  ) async throws(E) -> T {
    let result: Result<T, E> = await withCheckedContinuation { cont in
      let job: Job = {
        do throws(E) { cont.resume(returning: .success(try await body())) }
        catch { cont.resume(returning: .failure(error)) }
      }
      let outcome = continuation.yield(job)
      if case .terminated = outcome { preconditionFailure("SerialLane used after deinit") }
    }
    return try result.get()
  }
}
