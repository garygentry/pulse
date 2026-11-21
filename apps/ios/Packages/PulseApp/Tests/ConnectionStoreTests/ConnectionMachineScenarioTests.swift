import Foundation
import PulseKit
import Testing
@testable import ConnectionStore

/// Multi-step scenarios through the machine, with timers fired by `MachineDriver` as time advances.
@Suite("Connection machine scenarios")
struct ConnectionMachineScenarioTests {
  typealias F = MachineFixtures

  private func contains(_ actions: [ConnectionEffect.Action], _ match: (ConnectionEffect.Action) -> Bool) -> Bool {
    actions.contains(where: match)
  }

  private func isFetch(_ a: ConnectionEffect.Action) -> Bool { if case .fetch = a { true } else { false } }
  private func isOpen(_ a: ConnectionEffect.Action) -> Bool { if case .openStream = a { true } else { false } }

  @Test("An unanswered handshake is unreachable 9 s after activation, within 10 s")
  func handshakeTimeoutReachesUnreachableWithin10s() {
    var d = MachineDriver()
    d.send(.activate(F.g1))
    #expect(d.machine.state == .loading(serverStarting: false))
    d.advance(by: .milliseconds(8_999))
    #expect(d.machine.state == .loading(serverStarting: false))
    let fired = d.advance(by: .milliseconds(1))
    #expect(fired == [.handshakeWatchdog])
    #expect(d.machine.state == .unreachable)
    #expect(d.elapsed == .seconds(9) && d.elapsed < .seconds(10))
    #expect(d.log.map(\.action).contains(.cancelHandshake))
  }

  @Test("A silent stream goes stale 15 s after the last heard, and a heartbeat brings it back")
  func silentStreamGoesStaleAt15s() {
    var d = MachineDriver()
    d.goLive()
    #expect(d.machine.state == .live(lastHeard: F.date(0)))

    // Heartbeats every 5 s keep it live.
    for _ in 0..<6 {
      d.advance(by: .seconds(5))
      d.signal(.heartbeat)
    }
    #expect(d.machine.status == .live)
    let lastHeard = d.elapsed

    d.advance(by: .milliseconds(14_999))
    #expect(d.machine.status == .live)
    let r1 = d.advance(by: .milliseconds(1))
    #expect(r1 == [.stale])
    #expect(d.machine.state == .stale(lastHeard: F.date(30)))
    #expect(lastHeard == .seconds(30))

    d.advance(by: .seconds(3))
    d.signal(.heartbeat)
    #expect(d.machine.state == .live(lastHeard: F.date(48)))
  }

  @Test("A starting server stays loading through heartbeats; the first tick reads and goes live")
  func serverStartingThenFirstTick() {
    var d = MachineDriver()
    d.send(.activate(F.g1))
    d.handshake(.compatible(capabilities: F.caps))
    d.signal(.opened)
    d.read(.failed(.notReady))
    #expect(d.machine.state == .loading(serverStarting: true))

    for _ in 0..<8 {
      d.advance(by: .seconds(5))
      d.signal(.heartbeat)
    }
    // The read-retry timer re-read the home view meanwhile.
    #expect(d.log.contains { $0.action == .fetch(.overview) })
    // Heartbeats alone never make it live or stale (T1b re-arms).
    #expect(d.machine.state == .loading(serverStarting: true))
    #expect(!d.log.contains { $0.action == .log(.transition(from: "loading", to: "stale", reason: "timerFired")) })

    let actions = d.signal(.tick(id: "1:1", LiveTick(identities: ["overview": "o1"])))
    #expect(actions.contains(.fetch(.overview)) && actions.contains(.cancelTimer(.readRetry)))
    d.read(.succeeded(hasETag: true))
    #expect(d.machine.status == .live)
  }

  @Test("An overview without an ETag re-reads on the retry schedule and is never unhealthy")
  func overviewWithoutETagIsServerStarting() {
    var d = MachineDriver()
    d.send(.activate(F.g1))
    d.handshake(.compatible(capabilities: F.caps))
    d.read(.succeeded(hasETag: false))
    #expect(d.machine.state == .loading(serverStarting: true))
    let r2 = d.advanceUntilFired(.readRetry)
    #expect(r2)
    #expect(d.elapsed >= Timing.defaultRetryFloor)
    #expect(d.log.last?.action == .fetch(.overview))
    d.read(.succeeded(hasETag: true))
    #expect(d.machine.state == .loading(serverStarting: false))
  }

  @Test("Incompatible closes the stream, issues no read, and keeps retrying only the handshake")
  func incompatibleStopsReadsAndStream() {
    var d = MachineDriver()
    d.goLive()
    d.send(.operatorRetry)
    let actions = d.handshake(.incompatible(.updateServer))
    #expect(actions.contains(.closeStream))
    #expect(d.machine.state == .incompatible(.updateServer))
    let mark = d.log.count

    // Ten retries, each answered incompatible: only handshakes, delays never below the floor, capped at 60 s.
    var delays: [Duration] = []
    for _ in 0..<10 {
      guard case .scheduleTimer(.retry, let delay)? = d.log.last(where: {
        if case .scheduleTimer(.retry, _) = $0.action { true } else { false }
      })?.action else { Issue.record("no retry scheduled"); return }
      delays.append(delay)
      let r3 = d.advanceUntilFired(.retry)
      #expect(r3)
      #expect(d.machine.handshake == .inFlight(.retry))
      d.handshake(.incompatible(.updateServer))
    }
    let after = d.log[mark...].map(\.action)
    #expect(!after.contains(where: isFetch) && !after.contains(where: isOpen))
    #expect(!after.contains(.bringStreamReconnectForward))
    #expect(delays.allSatisfy { $0 >= Timing.defaultRetryFloor && $0 <= Timing.reconnectCap })
    #expect(delays.first == Timing.defaultRetryFloor)
    #expect(d.machine.state == .incompatible(.updateServer))
  }

  @Test("A server upgraded to an incompatible contract is detected at the next handshake")
  func upgradeIncompatibilityDetectedAtNextHandshake() {
    var d = MachineDriver()
    d.goLive()
    d.send(.background)
    d.advance(by: .seconds(60))
    let g2 = F.g1.next()
    d.send(.foreground(g2))
    #expect(d.machine.handshake == .inFlight(.foreground))
    d.handshake(.incompatible(.updateApp))
    #expect(d.machine.state == .incompatible(.updateApp))
    #expect(d.machine.state.isIncompatible)

    // A later upgrade back to compatible is picked up by the retry, without a new machine.
    let r4 = d.advanceUntilFired(.retry)
    #expect(r4)
    let actions = d.handshake(.compatible(capabilities: F.caps))
    #expect(actions.contains(.fetch(.overview)))
    #expect(actions.contains(.openStream(lastEventID: "1:1")))
    #expect(d.machine.generation == g2 && d.machine.state == .loading(serverStarting: false))
  }

  @Test("Unreachable retries after the floor and recovers to live in the same machine")
  func unreachableRecoversWithoutNewMachine() {
    var d = MachineDriver()
    d.send(.activate(F.g1))
    d.handshake(.failed(.unreachable(.refused)))
    #expect(d.machine.state == .unreachable)
    let r5 = d.advanceUntilFired(.retry)
    #expect(r5)
    #expect(d.elapsed >= Timing.defaultRetryFloor)
    #expect(d.machine.handshake == .inFlight(.retry))
    d.handshake(.compatible(capabilities: F.caps))
    #expect(d.machine.state == .loading(serverStarting: false))
    d.signal(.opened)
    d.read(.succeeded(hasETag: true))
    d.signal(.tick(id: "1:1", LiveTick(identities: ["overview": "o1"])))
    #expect(d.machine.status == .live && d.machine.generation == F.g1 && d.machine.reconnectAttempt == 0)
  }

  @Test("A read decode failure handshakes once, then waits for the normal retry")
  func readDecodeHandshakesWithoutLoop() {
    var d = MachineDriver()
    d.goLive()
    let actions = d.read(.failed(F.decodeError))
    #expect(actions.contains(.runHandshake) && d.machine.handshake == .inFlight(.decodeCheck))
    #expect(d.machine.state == .serverUnhealthy(reason: .decoding))
    let after = d.handshake(.compatible(capabilities: F.caps))
    #expect(!after.contains(.runHandshake) && !after.contains(where: isFetch))
    #expect(after.contains(.scheduleTimer(.retry, after: Timing.defaultRetryFloor)))
    #expect(d.machine.state == .serverUnhealthy(reason: .decoding))

    // The retry recovers through the normal handshake.
    let r6 = d.advanceUntilFired(.retry)
    #expect(r6)
    let recovered = d.handshake(.compatible(capabilities: F.caps))
    #expect(recovered.contains(.fetch(.overview)))
    #expect(d.machine.status == .stale)
  }

  @Test("Operator retry reads at once but defers the stream until the disconnect plus the floor")
  func operatorRetryDefersStreamOpen() {
    var d = MachineDriver()
    d.goLive()
    d.advance(by: .seconds(1))
    d.send(.operatorRetry)
    d.handshake(.incompatible(.updateServer))  // closes the stream at t = 1 s
    d.advance(by: .seconds(2))
    d.send(.operatorRetry)
    let actions = d.handshake(.compatible(capabilities: F.caps))
    #expect(actions.contains(.fetch(.overview)))
    #expect(actions.contains(.notifyViewsChanged(Set(ViewKind.allCases))))
    #expect(!actions.contains(where: isOpen))
    #expect(actions.contains(.scheduleTimer(.streamOpen, after: .seconds(8))))
    #expect(d.machine.stream == .pendingOpen)

    let r7 = d.advance(by: .milliseconds(7_999))
    #expect(r7.isEmpty)
    let r8 = d.advance(by: .milliseconds(1))
    #expect(r8 == [.streamOpen])
    #expect(d.log.last?.action == .openStream(lastEventID: "1:1"))
    #expect(d.elapsed == .seconds(11))
  }

  @Test("Foreground opens the stream with no floor delay")
  func foregroundOpensWithoutFloor() {
    var d = MachineDriver()
    d.goLive()
    d.signal(.closed(.serverClosed))
    d.send(.background)
    d.advance(by: .seconds(1))
    d.send(.foreground(F.g1.next()))
    let actions = d.handshake(.compatible(capabilities: F.caps))
    #expect(actions.contains(.openStream(lastEventID: "1:1")))
  }

  @Test("A result from the previous generation changes nothing")
  func previousGenerationIsIgnored() {
    var d = MachineDriver()
    d.goLive()
    d.send(.background)
    d.send(.foreground(F.g1.next()))
    let before = d.machine.snapshot
    for event: ConnectionEvent in [
      .handshakeCompleted(F.g1, .incompatible(.updateApp)), .readCompleted(F.g1, .overview, .failed(.timeout)),
      .stream(F.g1, .closed(.failed(.timeout))), .timerFired(F.g1, .handshakeWatchdog),
    ] {
      let actions = d.send(event)
      #expect(actions.count == 1 && actions.allSatisfy(F.isDrop))
    }
    #expect(d.machine.snapshot == before)
  }

  @Test("Every state change emits exactly one transition log, and unchanged kinds emit none")
  func transitionsAreLoggedOnce() {
    var d = MachineDriver()
    var changes = 0
    func run(_ body: (inout MachineDriver) -> Void) {
      let kind = d.machine.stateKind
      let mark = d.log.count
      body(&d)
      let logged = d.log[mark...].filter { if case .log(.transition) = $0.action { true } else { false } }
      if d.machine.stateKind != kind { changes += 1 }
      #expect(logged.count <= 1 || d.machine.stateKind != kind)
    }
    run { $0.send(.activate(F.g1)) }
    run { $0.handshake(.failed(.timeout)) }
    run { _ = $0.advanceUntilFired(.retry) }
    run { $0.handshake(.compatible(capabilities: F.caps)) }
    run { $0.signal(.opened) }
    run { $0.read(.succeeded(hasETag: true)) }
    run { $0.signal(.heartbeat) }
    run { $0.signal(.heartbeat) }
    run { $0.advance(by: .seconds(16)) }
    run { $0.signal(.heartbeat) }

    let transitions = d.log.map(\.action).filter { if case .log(.transition) = $0 { true } else { false } }
    // Activation (loading → loading) and the quiet read log nothing.
    #expect(transitions == [
      F.transition("loading", "unreachable", "handshakeCompleted"),
      F.transition("unreachable", "loading", "handshakeCompleted"),
      F.transition("loading", "live", "stream"),
      F.transition("live", "stale", "timerFired"),
      F.transition("stale", "live", "stream"),
    ])
    #expect(transitions.count == changes)
  }
}
