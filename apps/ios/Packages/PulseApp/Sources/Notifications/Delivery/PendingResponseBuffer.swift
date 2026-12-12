import Foundation
import PulseKit

/// Holds the latest tap response until start-up has finished, for at most the tap readiness hold.
/// - Latest only: a newer response replaces a held one and restarts the hold.
/// - Drained exactly once: `markReady()` releases the held response with `.ready`. After that, every response is
///   released at once.
/// - Bounded: when the hold expires first, the response is released `.holdExpired`, never again.
///
/// Concurrency: `@MainActor`. The timer is a main-actor `Task` sleeping on the injected clock.
@MainActor
public final class PendingResponseBuffer {
  public enum Release: Sendable, Equatable {
    /// Start-up had finished: attribution is possible.
    case ready
    /// The hold expired first: no attribution.
    case holdExpired
  }
  public typealias Sink = @MainActor (CapturedResponse, Release) -> Void

  private(set) var held: CapturedResponse?
  private(set) var isReady = false
  /// The hold expired while no sink was attached; `attach` releases it `.holdExpired`.
  private(set) var heldExpired = false
  private var sink: Sink?
  private var holdTask: Task<Void, Never>?
  private var lastSequence: UInt64 = 0
  private let clock: any Clock<Duration>
  private let hold: Duration

  init(clock: any Clock<Duration>, hold: Duration) {
    self.clock = clock
    self.hold = hold
  }

  func receive(_ response: CapturedResponse) {
    #if DEBUG
    DebugTapTiming.mark("received")
    #endif
    guard response.sequence > lastSequence else { return }
    lastSequence = response.sequence
    if isReady, let sink {
      sink(response, .ready)
      return
    }
    held = response
    heldExpired = false
    holdTask?.cancel()
    guard !isReady else { return }
    let clock = clock, hold = hold
    holdTask = Task { [weak self] in
      do { try await clock.sleep(for: hold) } catch { return }
      self?.expire()
    }
  }

  private func expire() {
    #if DEBUG
    DebugTapTiming.mark("holdExpired")
    #endif
    holdTask = nil
    guard let response = held, !isReady else { return }
    if let sink {
      held = nil
      sink(response, .holdExpired)
    } else {
      heldExpired = true
    }
  }

  /// Installed once by the coordinator.
  func attach(_ sink: @escaping Sink) {
    assert(self.sink == nil, "PendingResponseBuffer.attach called twice")
    self.sink = sink
    guard let response = held else { return }
    if isReady {
      held = nil
      sink(response, .ready)
    } else if heldExpired {
      held = nil
      heldExpired = false
      sink(response, .holdExpired)
    }
  }

  /// Called once at the end of start-up. Idempotent.
  func markReady() {
    guard !isReady else { return }
    isReady = true
    holdTask?.cancel()
    holdTask = nil
    guard let response = held, let sink else { return }
    held = nil
    heldExpired = false
    sink(response, .ready)
  }
}
