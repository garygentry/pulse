import ConnectionStore
import Foundation
import PulseKit
import PulseTestSupport
import Testing
@testable import Onboarding

/// Records handler calls without retaining values beyond the test.
@MainActor
final class ClaimRecorder {
  private(set) var calls: [(server: ServerID, value: String)] = []
  var handler: LinkParameterBroker.Handler {
    { [weak self] server, secret in self?.calls.append((server, secret.revealForRedemption())) }
  }
}

@MainActor
@Suite("LinkParameterBroker", .timeLimit(.minutes(1)))
struct LinkParameterBrokerTests {
  static let token = "AAAAAAAAAAAAAAAAAAAAAA"

  final class ErrorLog { var messages: [String] = [] }

  func makeBroker(_ clock: TestClock, errors: ErrorLog = ErrorLog()) -> LinkParameterBroker {
    LinkParameterBroker(clock: clock, onProgrammerError: { errors.messages.append($0) })
  }

  /// Lets main-actor work scheduled by the clock (expiry) run.
  func settle() async { for _ in 0..<200 { await Task.yield() } }

  @Test("Discard drops a held value; the claimant never sees it, even after the claim hold")
  func discardNeverHandsOff() async {
    let clock = TestClock()
    let broker = makeBroker(clock)
    let recorder = ClaimRecorder()
    broker.claim("pair", handler: recorder.handler)
    let hold = broker.hold(["pair": Self.token])
    #expect(hold != nil)
    #expect(broker.heldCount == 1)
    broker.discard(hold)
    #expect(broker.heldCount == 0)
    #expect(broker.handOff(hold, to: .make()) == 0)
    await clock.advance(by: Timing.claimHold + .seconds(1))
    await settle()
    #expect(recorder.calls.isEmpty)
    #expect(broker.awaitingNames.isEmpty)
  }

  @Test("Handoff delivers once to the claimant with the server and the original value")
  func handOffDelivers() {
    let broker = makeBroker(TestClock())
    let recorder = ClaimRecorder()
    broker.claim("pair", handler: recorder.handler)
    let hold = broker.hold(["pair": Self.token])
    let server = ServerID.make()
    #expect(broker.handOff(hold, to: server) == 1)
    #expect(recorder.calls.count == 1)
    #expect(recorder.calls.first?.server == server)
    #expect(recorder.calls.first?.value == Self.token)
    #expect(broker.handOff(hold, to: server) == 0)      // a hold is consumed once
    #expect(recorder.calls.count == 1)
    #expect(broker.heldCount == 0)
  }

  @Test("A held value has no timer: ten minutes later a handoff still delivers")
  func holdHasNoTimer() async {
    let clock = TestClock()
    let broker = makeBroker(clock)
    let recorder = ClaimRecorder()
    broker.claim("pair", handler: recorder.handler)
    let hold = broker.hold(["pair": Self.token])
    #expect(clock.sleeperCount == 0)
    await clock.advance(by: .seconds(600))
    await settle()
    #expect(broker.heldCount == 1)
    #expect(broker.handOff(hold, to: .make()) == 1)
    #expect(recorder.calls.count == 1)
  }

  @Test("A late claim within the claim hold receives the parked value")
  func lateClaimWithinHold() async {
    let clock = TestClock()
    let broker = makeBroker(clock)
    let hold = broker.hold(["pair": Self.token])
    let server = ServerID.make()
    #expect(broker.handOff(hold, to: server) == 1)
    #expect(broker.awaitingNames == ["pair"])
    #expect(await clock.waitForSleepers(1))
    await clock.advance(by: Timing.claimHold - .seconds(1))
    await settle()
    #expect(broker.awaitingNames == ["pair"])
    let recorder = ClaimRecorder()
    broker.claim("pair", handler: recorder.handler)
    #expect(recorder.calls.count == 1)
    #expect(recorder.calls.first?.server == server)
    #expect(recorder.calls.first?.value == Self.token)
    #expect(broker.awaitingNames.isEmpty)
    await settle()
    #expect(clock.sleeperCount == 0)                     // the expiry was cancelled
  }

  @Test("With no claim, the parked value is dropped at the claim hold")
  func parkedValueExpires() async {
    let clock = TestClock()
    let broker = makeBroker(clock)
    _ = broker.handOff(broker.hold(["pair": Self.token]), to: .make())
    #expect(await clock.waitForSleepers(1))
    await clock.advance(by: Timing.claimHold)
    for _ in 0..<10_000 where !broker.awaitingNames.isEmpty { await Task.yield() }
    #expect(broker.awaitingNames.isEmpty)
    let recorder = ClaimRecorder()
    broker.claim("pair", handler: recorder.handler)
    #expect(recorder.calls.isEmpty)
  }

  @Test("The latest parked value for a name wins")
  func latestParkedWins() async {
    let clock = TestClock()
    let broker = makeBroker(clock)
    let first = ServerID.make(), second = ServerID.make()
    _ = broker.handOff(broker.hold(["pair": "BBBBBBBBBBBBBBBBBBBBBB"]), to: first)
    _ = broker.handOff(broker.hold(["pair": Self.token]), to: second)
    let recorder = ClaimRecorder()
    broker.claim("pair", handler: recorder.handler)
    #expect(recorder.calls.count == 1)
    #expect(recorder.calls.first?.server == second)
    #expect(recorder.calls.first?.value == Self.token)
  }

  @Test("Unretained extras are never stored")
  func unretainedExtrasDropped() {
    let broker = makeBroker(TestClock())
    let hold = broker.hold(["pair": Self.token, "foo": "bar"])
    #expect(broker.heldNames(hold) == ["pair"])
    #expect(broker.hold(["foo": "bar", "other": "x"]) == nil)
    #expect(broker.heldCount == 1)
    #expect(broker.retainedNames == ["pair"])
  }

  @Test("A registered claim is retained alongside the known names")
  func registeredClaimRetained() {
    let broker = makeBroker(TestClock())
    let recorder = ClaimRecorder()
    broker.claim("label", handler: recorder.handler)
    #expect(broker.retainedNames == ["pair", "label"])
    let hold = broker.hold(["label": "x", "foo": "y"])
    #expect(broker.heldNames(hold) == ["label"])
    #expect(broker.handOff(hold, to: .make()) == 1)
    #expect(recorder.calls.map(\.value) == ["x"])
  }

  @Test("Duplicate, reserved and invalid claims are programmer errors and register nothing")
  func misuse() {
    let errors = ErrorLog()
    let broker = makeBroker(TestClock(), errors: errors)
    let first = ClaimRecorder(), second = ClaimRecorder(), reserved = ClaimRecorder()
    broker.claim("pair", handler: first.handler)
    broker.claim("pair", handler: second.handler)
    #expect(errors.messages.count == 1)
    broker.claim("url", handler: reserved.handler)
    #expect(errors.messages.count == 2)
    broker.claim("v", handler: reserved.handler)
    broker.claim("Bad", handler: reserved.handler)
    broker.claim("", handler: reserved.handler)
    broker.claim(String(repeating: "a", count: 33), handler: reserved.handler)
    #expect(errors.messages.count == 6)
    #expect(broker.retainedNames == ["pair"])
    #expect(broker.handOff(broker.hold(["pair": Self.token, "url": "x", "v": "1"]), to: .make()) == 1)
    #expect(first.calls.count == 1)
    #expect(second.calls.isEmpty)
    #expect(reserved.calls.isEmpty)
    for message in errors.messages { #expect(!message.contains(Self.token)) }
  }

  @Test("Name validation", arguments: [
    ("pair", true), ("a", true), ("a-1", true), (String(repeating: "a", count: 32), true),
    ("1a", false), ("-a", false), ("aB", false), ("a_b", false), ("", false), (String(repeating: "a", count: 33), false),
  ])
  func nameValidation(_ name: String, _ valid: Bool) {
    #expect(LinkParameterBroker.isValidName(name) == valid)
  }
}
