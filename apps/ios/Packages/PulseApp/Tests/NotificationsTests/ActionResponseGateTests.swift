import Foundation
import NotificationsCore
import PulseKit
import PulseTestSupport
import Synchronization
import Testing
@testable import Notifications

@MainActor
@Suite("ActionResponseGate", .timeLimit(.minutes(1)))
struct ActionResponseGateTests {
  /// Counts completion-handler calls from any thread.
  final class Completions: Sendable {
    private let value = Mutex(0)
    var count: Int { value.withLock { $0 } }
    var handler: @Sendable () -> Void { { [self] in value.withLock { $0 += 1 } } }
  }

  /// A responder that claims one identifier and records what it handled. When `gated`, `handle` waits until
  /// `release()`.
  final class Responder: NotificationActionResponder {
    private struct State {
      var handled: [CapturedActionResponse] = []
      var waiters: [CheckedContinuation<Void, Never>] = []
      var released = false
    }
    let identifier: String
    let gated: Bool
    private let state = Mutex(State())

    init(_ identifier: String = "PULSE_ACK", gated: Bool = false) {
      self.identifier = identifier
      self.gated = gated
    }

    var handled: [CapturedActionResponse] { state.withLock { $0.handled } }

    func claims(actionIdentifier: String) -> Bool { actionIdentifier == identifier }

    func handle(_ response: CapturedActionResponse) async {
      state.withLock { $0.handled.append(response) }
      guard gated else { return }
      await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        let resumeNow = state.withLock { s -> Bool in
          if s.released { return true }
          s.waiters.append(continuation)
          return false
        }
        if resumeNow { continuation.resume() }
      }
    }

    func release() {
      let waiters = state.withLock { s -> [CheckedContinuation<Void, Never>] in
        s.released = true
        defer { s.waiters = [] }
        return s.waiters
      }
      for waiter in waiters { waiter.resume() }
    }
  }

  final class Fallbacks {
    var responses: [CapturedResponse] = []
  }

  static let delivered = Date(timeIntervalSince1970: 1_000)
  static let key = PushServerKey(raw: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!)

  static func pending(_ identifier: String = "PULSE_ACK", sequence: UInt64 = 1) -> PendingAction {
    PendingAction(sequence: sequence, actionIdentifier: identifier, userText: nil, requestIdentifier: "req",
                  threadIdentifier: "thread", deliveredAt: delivered, receivedAt: .now,
                  notification: PayloadInterpreter.interpret(userInfo: [:], deliveredAt: delivered),
                  userInfoJSON: nil)
  }

  func make(_ clock: TestClock, fallbacks: Fallbacks = Fallbacks()) -> ActionResponseGate {
    ActionResponseGate(clock: clock) { fallbacks.responses.append($0) }
  }

  @Test("Completion is called once, after handle returns")
  func completionOnceAfterHandleReturns() async {
    let clock = TestClock()
    let gate = make(clock)
    let responder = Responder(gated: true)
    gate.setResponders([responder])
    gate.markReady { _ in .pushServer(Self.key) }
    let completions = Completions()
    gate.submit(Self.pending(), completion: completions.handler)
    #expect(await mainEventually { responder.handled.count == 1 })
    #expect(completions.count == 0, "not completed while handle runs")
    responder.release()
    #expect(await mainEventually { completions.count == 1 })
    await clock.advance(by: .seconds(10))
    #expect(completions.count == 1)
    #expect(responder.handled.first?.attribution == .pushServer(Self.key))
  }

  @Test("A responder that never returns is completed at the cap")
  func neverReturningResponderCompletedAtCap() async {
    let clock = TestClock()
    let gate = make(clock)
    let responder = Responder(gated: true)
    gate.setResponders([responder])
    gate.markReady { _ in .pushOff }
    let completions = Completions()
    gate.submit(Self.pending(), completion: completions.handler)
    #expect(await mainEventually { responder.handled.count == 1 })
    #expect(await clock.waitForSleepers(1))
    await clock.advance(by: Timing.actionCompletionCap - .milliseconds(1))
    #expect(completions.count == 0)
    await clock.advance(by: .milliseconds(1))
    #expect(await mainEventually { completions.count == 1 })
    responder.release()
    for _ in 0..<200 { await Task.yield() }
    #expect(completions.count == 1, "handle returning after the cap does not complete again")
  }

  @Test("Before readiness the gate asks for app start, then waits")
  func preReadyCallsRequestAppStartThenWaits() async {
    let clock = TestClock()
    let gate = make(clock)
    let responder = Responder()
    gate.setResponders([responder])
    var starts = 0
    gate.requestAppStart = { starts += 1 }
    let completions = Completions()
    gate.submit(Self.pending(), completion: completions.handler)
    #expect(await mainEventually { starts == 1 })
    #expect(await mainEventually { gate.readyWaiters.count == 1 })
    #expect(responder.handled.isEmpty, "the responder waits for readiness")
    #expect(completions.count == 0)
  }

  @Test("markReady releases the held action with attribution")
  func markReadyReleasesWithAttribution() async {
    let clock = TestClock()
    let gate = make(clock)
    let responder = Responder()
    gate.setResponders([responder])
    let completions = Completions()
    gate.submit(Self.pending(), completion: completions.handler)
    #expect(await mainEventually { gate.readyWaiters.count == 1 })
    var askedFor: Date?
    gate.markReady { date in
      askedFor = date
      return .formerServer(Self.key)
    }
    #expect(await mainEventually { responder.handled.count == 1 })
    #expect(responder.handled.first?.attribution == .formerServer(Self.key))
    #expect(askedFor == Self.delivered)
    #expect(await mainEventually { completions.count == 1 })
    #expect(gate.readyWaiters.isEmpty)
  }

  @Test("No readiness within the hold: the responder runs with nil attribution")
  func noReadinessWithinHoldGivesNilAttribution() async {
    let clock = TestClock()
    let gate = make(clock)
    let responder = Responder()
    gate.setResponders([responder])
    let completions = Completions()
    gate.submit(Self.pending(), completion: completions.handler)
    #expect(await mainEventually { gate.readyWaiters.count == 1 })
    #expect(await clock.waitForSleepers(2), "cap and hold")
    await clock.advance(by: Timing.actionReadinessHold)
    #expect(await mainEventually { responder.handled.count == 1 })
    #expect(responder.handled.first?.attribution == nil)
    #expect(await mainEventually { completions.count == 1 })
    #expect(await mainEventually { gate.readyWaiters.isEmpty }, "the losing waiter was removed")
  }

  @Test("Unclaimed after readiness: completed at once and routed as a custom tap")
  func unclaimedAfterReadyCompletesImmediatelyAndFallsBackAsCustom() {
    let fallbacks = Fallbacks()
    let gate = make(TestClock(), fallbacks: fallbacks)
    gate.setResponders([Responder("PULSE_ACK")])
    gate.markReady { _ in .pushOff }
    let completions = Completions()
    gate.submit(Self.pending("OTHER_ACTION", sequence: 7), completion: completions.handler)
    #expect(completions.count == 1)
    #expect(fallbacks.responses.map(\.sequence) == [7])
    #expect(fallbacks.responses.first?.action == .custom("OTHER_ACTION"))
  }

  @Test("Unclaimed after the hold: completed and routed as a custom tap")
  func unclaimedAfterHoldFallsBack() async {
    let clock = TestClock()
    let fallbacks = Fallbacks()
    let gate = make(clock, fallbacks: fallbacks)
    let completions = Completions()
    gate.submit(Self.pending("PULSE_SILENCE_1H"), completion: completions.handler)
    #expect(completions.count == 0, "deferred: no responder can be known before readiness")
    #expect(await clock.waitForSleepers(2))
    await clock.advance(by: Timing.actionReadinessHold)
    #expect(await mainEventually { completions.count == 1 })
    #expect(fallbacks.responses.first?.action == .custom("PULSE_SILENCE_1H"))
  }

  @Test("Cancelling a waiter does not hang and removes it")
  func waiterCancellationDoesNotHang() async {
    let clock = TestClock()
    let gate = make(clock)
    let waiting = Task { @MainActor in await gate.waitUntilReady(atMost: .seconds(3600)) }
    #expect(await mainEventually { gate.readyWaiters.count == 1 })
    waiting.cancel()
    await waiting.value
    #expect(await mainEventually { gate.readyWaiters.isEmpty })
    #expect(!gate.isReady)
  }

  @Test("CompletionOnce fires exactly once under concurrent calls")
  func completionOnceConcurrent() async {
    let completions = Completions()
    let once = CompletionOnce(completions.handler)
    let fired = await withTaskGroup(of: Bool.self) { group in
      for _ in 0..<64 { group.addTask { once.fire() } }
      var wins = 0
      for await won in group where won { wins += 1 }
      return wins
    }
    #expect(fired == 1)
    #expect(completions.count == 1)
  }

  @Test("Only PULSE_* identifiers are logged as themselves")
  func logNames() {
    #expect(ActionResponseGate.logName("PULSE_ACK") == "PULSE_ACK")
    #expect(ActionResponseGate.logName("PULSE_SILENCE_24H") == "PULSE_SILENCE_24H")
    #expect(ActionResponseGate.logName("custom.action") == "other")
    #expect(ActionResponseGate.logName("PULSE_ack token") == "other")
  }
}
