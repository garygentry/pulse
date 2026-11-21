import Foundation
import PulseKit
import PulseTestSupport
import Testing
@testable import ConnectionStore

/// One test per row of the connection transition table, each asserting the status, the phase fields and the exact
/// effect list.
@Suite("Connection machine transition table")
struct ConnectionMachineTests {
  typealias F = MachineFixtures
  let g1 = MachineFixtures.g1

  // MARK: Lifecycle and operator events

  @Test("A1: activate resets everything and starts the activation handshake")
  func A1_activate() {
    var m = ConnectionMachine(
      generation: g1, policy: ReconnectPolicy(floor: .seconds(3)), random: SeededRandomSource(seed: 1),
      anchor: F.anchor)
    m.force(
      status: .live, handshake: .compatible, stream: .open, hasData: true, lastHeard: .some(F.at(1)),
      lastDataAt: .some(F.at(1)), disconnectAt: .some(F.at(0.5)), isForeground: false,
      lastIdentities: [.overview: "x"], lastEventID: .some("1:9"))
    let g2 = g1.next()
    let effects = m.handle(.activate(g2), now: F.at(2))
    #expect(F.actions(effects, generation: g2) == F.startHandshake(.activation) + [F.transition("live", "loading", "activate")])
    #expect(m.generation == g2)
    #expect(m.status == .loading(serverStarting: false))
    #expect(m.state == .loading(serverStarting: false))
    #expect(!m.hasData && m.lastHeard == nil && m.lastDataAt == nil && m.lastFailure == nil)
    #expect(m.disconnectAt == nil && m.lastEventID == nil && m.lastIdentities.isEmpty)
    #expect(m.retryFloor == Timing.defaultRetryFloor && m.reconnectAttempt == 0)
    #expect(m.stream == .closed && m.isForeground && m.handshake == .inFlight(.activation))
  }

  @Test("A2: foreground starts a fresh connection and marks an old live state stale")
  func A2_foreground() {
    var m = F.forced(
      status: .live, stream: .open, lastHeard: F.at(0), disconnectAt: F.at(0), lastEventID: "1:4",
      lastIdentities: [.overview: "a"])
    m.force(isForeground: false)
    let g2 = g1.next()
    let effects = m.handle(.foreground(g2), now: F.at(20))
    #expect(F.actions(effects, generation: g2) == F.startHandshake(.foreground) + [F.transition("live", "stale", "foreground")])
    #expect(m.status == .stale && m.state == .stale(lastHeard: F.date(0)))
    #expect(m.generation == g2 && m.isForeground && m.stream == .closed && m.disconnectAt == nil)
    #expect(m.lastEventID == "1:4" && m.lastIdentities == [.overview: "a"])

    // Recently heard: unchanged.
    var recent = F.forced(status: .live, lastHeard: F.at(0))
    _ = recent.handle(.background, now: F.at(1))
    #expect(F.actions(recent.handle(.foreground(g2), now: F.at(5)), generation: g2) == F.startHandshake(.foreground))
    #expect(recent.status == .live)

    // No data: loading.
    var empty = F.forced(status: .failure(.unreachable), handshake: .none, stream: .closed, hasData: false)
    let actions = F.actions(empty.handle(.foreground(g2), now: F.at(5)), generation: g2)
    #expect(actions == F.startHandshake(.foreground) + [F.transition("unreachable", "loading", "foreground")])
    #expect(empty.status == .loading(serverStarting: false))
  }

  @Test("B1: background closes the stream and disarms every timer")
  func B1_background() {
    var m = F.forced(status: .live, handshake: .compatible, stream: .open, lastHeard: F.at(0), disconnectAt: F.at(0))
    let effects = m.handle(.background, now: F.at(1))
    #expect(F.actions(effects) == [.closeStream] + TimerID.allCases.map { .cancelTimer($0) })
    #expect(m.status == .live && !m.isForeground && m.handshake == .none && m.stream == .closed)
    #expect(m.disconnectAt == nil)
  }

  @Test("C4: operator retry handshakes now and brings a reconnecting stream forward")
  func C4_operatorRetry() {
    var m = F.forced(status: .failure(.unreachable), handshake: .none, stream: .reconnecting, hasData: false)
    let effects = m.handle(.operatorRetry, now: F.at(3))
    #expect(F.actions(effects) == [
      .cancelTimer(.retry), .log(.retry(trigger: .operator, attempt: 0, delay: .zero)),
    ] + F.startHandshake(.operatorRetry) + [
      .bringStreamReconnectForward, F.transition("unreachable", "loading", "operatorRetry"),
    ])
    #expect(m.status == .loading(serverStarting: false) && m.handshake == .inFlight(.operatorRetry))

    // With data the failure stays until the handshake answers; incompatible always stays.
    var withData = F.forced(status: .failure(.unreachable), handshake: .none, stream: .closed)
    #expect(F.actions(withData.handle(.operatorRetry, now: F.at(3))).last == F.startHandshake(.operatorRetry).last)
    #expect(withData.status == .failure(.unreachable))
    var incompatible = F.forced(status: .incompatible(.updateServer), handshake: .none, stream: .closed, hasData: false)
    _ = incompatible.handle(.operatorRetry, now: F.at(3))
    #expect(incompatible.status == .incompatible(.updateServer))

    // Background: ignored.
    var background = F.forced(status: .failure(.unreachable), handshake: .none)
    _ = background.handle(.background, now: F.at(1))
    let before = background.snapshot
    #expect(background.handle(.operatorRetry, now: F.at(2)).isEmpty)
    #expect(background.snapshot == before)
  }

  @Test("P1: a path change brings the failure retry forward, never before the floor")
  func P1_pathChanged() {
    let failure = ConnectionMachine.Failure(error: .unreachable(.offline), at: F.at(0), retryAfter: nil)
    var m = F.forced(status: .failure(.unreachable), handshake: .none, stream: .reconnecting, lastFailure: failure)
    let before = m.snapshot
    #expect(F.actions(m.handle(.pathChanged, now: F.at(4))) == [
      .scheduleTimer(.retry, after: .seconds(6)), .bringStreamReconnectForward,
    ])
    #expect(m.snapshot == before)
    // Past the floor: at once.
    #expect(F.actions(m.handle(.pathChanged, now: F.at(30))).first == .scheduleTimer(.retry, after: .zero))

    // Not failing and no reconnecting stream: nothing.
    var live = F.forced(status: .live, stream: .open, lastHeard: F.at(0))
    #expect(live.handle(.pathChanged, now: F.at(1)).isEmpty)

    // Background: ignored.
    _ = m.handle(.background, now: F.at(31))
    #expect(m.handle(.pathChanged, now: F.at(32)).isEmpty)
  }

  // MARK: Handshake results

  @Test("H1: a compatible handshake fetches the home view and opens the stream")
  func H1_compatible() {
    var m = F.forced(
      status: .failure(.unreachable), handshake: .inFlight(.operatorRetry), stream: .closed,
      lastDataAt: F.at(0), lastFailure: .init(error: .timeout, at: F.at(0), retryAfter: nil), lastEventID: "3:7")
    let effects = m.handle(.handshakeCompleted(g1, .compatible(capabilities: F.caps)), now: F.at(12))
    #expect(F.actions(effects) == [
      .cancelTimer(.handshakeWatchdog), .cancelTimer(.retry), .log(.handshakeOutcome("compatible")),
      .fetch(.overview), .openStream(lastEventID: "3:7"), .notifyViewsChanged(Set(ViewKind.allCases)),
      F.transition("unreachable", "stale", "handshakeCompleted"),
    ])
    #expect(m.status == .stale && m.handshake == .compatible && m.capabilities == F.caps && m.lastFailure == nil)
    #expect(m.stream == .connecting)

    // From loading after activation: status unchanged, no notify.
    var fresh = F.activated()
    let actions = F.actions(fresh.handle(.handshakeCompleted(g1, .compatible(capabilities: [])), now: F.at(1)))
    #expect(actions == [
      .cancelTimer(.handshakeWatchdog), .cancelTimer(.retry), .log(.handshakeOutcome("compatible")),
      .fetch(.overview), .openStream(lastEventID: nil),
    ])
    #expect(fresh.status == .loading(serverStarting: false))

    // From incompatible without data: loading.
    var upgraded = F.forced(
      status: .incompatible(.updateServer), handshake: .inFlight(.retry), stream: .closed, hasData: false)
    _ = upgraded.handle(.handshakeCompleted(g1, .compatible(capabilities: F.caps)), now: F.at(1))
    #expect(upgraded.status == .loading(serverStarting: false))

    // No handshake in flight: dropped, nothing changes.
    var idle = F.forced(status: .live, handshake: .compatible, lastHeard: F.at(0))
    let before = idle.snapshot
    let dropped = F.actions(idle.handle(.handshakeCompleted(g1, .compatible(capabilities: [])), now: F.at(1)))
    #expect(dropped.count == 1 && dropped.allSatisfy(F.isDrop))
    #expect(idle.snapshot == before)
  }

  @Test("H1d: a compatible decode-check handshake waits for the normal retry")
  func H1d_compatibleDecodeCheck() {
    var m = F.forced(status: .failure(.unhealthy(.decoding)), handshake: .inFlight(.decodeCheck), stream: .open)
    let effects = m.handle(.handshakeCompleted(g1, .compatible(capabilities: F.caps)), now: F.at(1))
    #expect(F.actions(effects) == [
      .cancelTimer(.handshakeWatchdog), .log(.handshakeOutcome("compatible")),
      .log(.retry(trigger: .automatic, attempt: 0, delay: .seconds(10))), .scheduleTimer(.retry, after: .seconds(10)),
    ])
    #expect(m.status == .failure(.unhealthy(.decoding)) && m.handshake == .none && m.capabilities == F.caps)
    #expect(m.reconnectAttempt == 1)
  }

  @Test("H2: an incompatible handshake closes the stream and schedules a retry")
  func H2_incompatible() {
    var m = F.forced(
      status: .live, handshake: .inFlight(.foreground), stream: .open, lastHeard: F.at(0),
      lastIdentities: [.overview: "a"])
    let effects = m.handle(.handshakeCompleted(g1, .incompatible(.updateServer)), now: F.at(2))
    #expect(F.actions(effects) == [
      .cancelTimer(.handshakeWatchdog), .log(.handshakeOutcome("server-too-old")), .cancelTimer(.streamOpen),
      .closeStream,
    ] + F.failureTimers() + [F.transition("live", "incompatible", "handshakeCompleted")])
    #expect(m.status == .incompatible(.updateServer) && m.state == .incompatible(.updateServer))
    #expect(!m.hasData && m.lastIdentities.isEmpty && m.stream == .closed && m.disconnectAt == F.at(2))
    #expect(m.handshake == .none)
    #expect(!F.actions(effects).contains { if case .fetch = $0 { true } else { false } })

    var app = F.forced(status: .loading(serverStarting: false), handshake: .inFlight(.activation), stream: .closed)
    let appActions = F.actions(app.handle(.handshakeCompleted(g1, .incompatible(.updateApp)), now: F.at(1)))
    #expect(appActions.contains(.log(.handshakeOutcome("client-too-old"))))
    #expect(!appActions.contains(.closeStream))
  }

  @Test("H3: a cancelled handshake changes nothing but the handshake phase")
  func H3_cancelled() {
    var m = F.activated()
    #expect(m.handle(.handshakeCompleted(g1, .failed(.cancelled)), now: F.at(1)).isEmpty)
    #expect(m.handshake == .none && m.status == .loading(serverStarting: false))
  }

  @Test("H4: a not-ready handshake is loading with the server starting, retried later")
  func H4_notReady() {
    var m = F.activated()
    let effects = m.handle(.handshakeCompleted(g1, .failed(.notReady)), now: F.at(1))
    #expect(F.actions(effects) == [
      .cancelTimer(.handshakeWatchdog), .log(.retry(trigger: .automatic, attempt: 0, delay: .seconds(10))),
      .scheduleTimer(.retry, after: .seconds(10)),
    ])
    #expect(m.status == .loading(serverStarting: true) && m.state == .loading(serverStarting: true))
    #expect(m.handshake == .none)
  }

  @Test("H5: other handshake failures enter their failure state")
  func H5_failed() {
    var m = F.activated()
    let effects = m.handle(.handshakeCompleted(g1, .failed(.certificateUntrusted)), now: F.at(1))
    #expect(F.actions(effects) == [
      .cancelTimer(.handshakeWatchdog), .log(.handshakeOutcome("certificateUntrusted")),
    ] + F.failureTimers() + [F.transition("loading", "certificateNotTrusted", "handshakeCompleted")])
    #expect(m.state == .certificateNotTrusted && m.handshake == .none)
    #expect(m.lastFailure == .init(error: .certificateUntrusted, at: F.at(1), retryAfter: nil))

    // Retry-After raises the delay.
    var limited = F.activated()
    let server = PulseError.server(
      status: 503, code: .known(.cycleBuildFailed), message: "busy", retryAfter: .seconds(45))
    let limitedActions = F.actions(limited.handle(.handshakeCompleted(g1, .failed(server)), now: F.at(1)))
    #expect(limitedActions.contains(.scheduleTimer(.retry, after: .seconds(45))))
    #expect(limited.state == .serverUnhealthy(reason: .api(code: "CYCLE_BUILD_FAILED", message: "busy")))

    // A session decode failure: unhealthy, no immediate handshake.
    var decode = F.activated()
    let decodeActions = F.actions(decode.handle(.handshakeCompleted(g1, .failed(F.decodeError)), now: F.at(1)))
    #expect(decode.state == .serverUnhealthy(reason: .decoding))
    #expect(!decodeActions.contains(.runHandshake))
    #expect(decodeActions.contains(.scheduleTimer(.retry, after: .seconds(10))))
  }

  // MARK: Read results

  @Test("R1: a read with data while heard recently is live")
  func R1_succeeded() {
    var m = F.forced(status: .loading(serverStarting: false), stream: .open, hasData: false, lastHeard: F.at(0))
    let effects = m.handle(.readCompleted(g1, .overview, .succeeded(hasETag: true)), now: F.at(2))
    #expect(F.actions(effects) == [.cancelTimer(.readRetry), F.transition("loading", "live", "readCompleted")])
    #expect(m.status == .live && m.state == .live(lastHeard: F.date(0)))
    #expect(m.hasData && m.lastDataAt == F.at(2) && m.reconnectAttempt == 0)

    // Not heard: loading(false); any success for another view counts.
    var quiet = F.forced(status: .loading(serverStarting: true), stream: .connecting, hasData: false)
    #expect(F.actions(quiet.handle(.readCompleted(g1, .alerts, .succeeded(hasETag: false)), now: F.at(2)))
      == [.cancelTimer(.readRetry)])
    #expect(quiet.status == .loading(serverStarting: false) && quiet.hasData)

    // Live and stale are unchanged.
    var stale = F.forced(status: .stale, lastHeard: F.at(0))
    _ = stale.handle(.readCompleted(g1, .overview, .succeeded(hasETag: true)), now: F.at(30))
    #expect(stale.status == .stale)

    // Guard: no compatible handshake, or failing → dropped.
    var notReady = F.forced(status: .loading(serverStarting: false), handshake: .inFlight(.activation))
    let before = notReady.snapshot
    #expect(F.actions(notReady.handle(.readCompleted(g1, .overview, .succeeded(hasETag: true)), now: F.at(1)))
      .allSatisfy(F.isDrop))
    #expect(notReady.snapshot == before)
  }

  @Test("R2: an overview without an ETag is the server starting, never unhealthy")
  func R2_overviewWithoutETag() {
    var m = F.forced(status: .loading(serverStarting: false), hasData: false)
    let effects = m.handle(.readCompleted(g1, .overview, .succeeded(hasETag: false)), now: F.at(1))
    #expect(F.actions(effects) == [
      .log(.retry(trigger: .automatic, attempt: 0, delay: .seconds(10))), .scheduleTimer(.readRetry, after: .seconds(10)),
    ])
    #expect(m.state == .loading(serverStarting: true) && !m.hasData)
  }

  @Test("R3: a not-ready read is the server starting")
  func R3_notReady() {
    var m = F.forced(status: .live, lastHeard: F.at(0))
    let effects = m.handle(.readCompleted(g1, .overview, .failed(.notReady)), now: F.at(1))
    #expect(F.actions(effects) == [
      .log(.retry(trigger: .automatic, attempt: 0, delay: .seconds(10))), .scheduleTimer(.readRetry, after: .seconds(10)),
      F.transition("live", "loading", "readCompleted"),
    ])
    #expect(m.state == .loading(serverStarting: true) && !m.hasData)
  }

  @Test("R4: a cancelled read changes nothing")
  func R4_cancelled() {
    var m = F.forced(status: .live, lastHeard: F.at(0))
    let before = m.snapshot
    #expect(m.handle(.readCompleted(g1, .overview, .failed(.cancelled)), now: F.at(1)).isEmpty)
    #expect(m.snapshot == before)
  }

  @Test("D3: a read decode failure is unhealthy plus an immediate handshake")
  func D3_decoding() {
    var m = F.forced(status: .live, stream: .open, lastHeard: F.at(0))
    let effects = m.handle(.readCompleted(g1, .overview, .failed(F.decodeError)), now: F.at(1))
    #expect(F.actions(effects) == [
      .cancelTimer(.stale), .cancelTimer(.readRetry), .cancelTimer(.handshakeWatchdog),
    ] + F.startHandshake(.decodeCheck) + [F.transition("live", "serverUnhealthy", "readCompleted")])
    #expect(m.state == .serverUnhealthy(reason: .decoding) && m.handshake == .inFlight(.decodeCheck))
    #expect(m.hasData && m.stream == .open && m.reconnectAttempt == 0)
  }

  @Test("R5: other read failures enter their failure state and keep the stream and data")
  func R5_failed() {
    var m = F.forced(status: .live, stream: .open, lastHeard: F.at(0))
    let effects = m.handle(.readCompleted(g1, .estate, .failed(.unreachable(.refused))), now: F.at(1))
    #expect(F.actions(effects) == F.failureTimers() + [F.transition("live", "unreachable", "readCompleted")])
    #expect(m.state == .unreachable && m.hasData && m.stream == .open && m.handshake == .none)

    var bundle = F.forced(status: .live, stream: .pendingOpen, lastHeard: F.at(0))
    let bundleActions = F.actions(
      bundle.handle(.readCompleted(g1, .overview, .failed(.bundle(kind: .known(.missing), message: "gone"))), now: F.at(1)))
    #expect(bundleActions.first == .cancelTimer(.streamOpen) && bundle.stream == .closed)
    #expect(bundle.state == .serverUnhealthy(reason: .bundle(kind: "missing", message: "gone")))
  }

  @Test("D1: a result from another generation or in the background changes nothing")
  func D1_dropRule() {
    var m = F.forced(status: .live, handshake: .inFlight(.foreground), stream: .open, lastHeard: F.at(0))
    let before = m.snapshot
    let old = Generation.initial
    let stale: [ConnectionEvent] = [
      .handshakeCompleted(old, .incompatible(.updateApp)), .readCompleted(old, .overview, .failed(.timeout)),
      .stream(old, .closed(.failed(.timeout))), .timerFired(old, .handshakeWatchdog),
    ]
    for event in stale {
      let actions = F.actions(m.handle(event, now: F.at(1)))
      #expect(actions.count == 1 && actions.allSatisfy(F.isDrop))
      #expect(m.snapshot == before)
    }

    _ = m.handle(.background, now: F.at(2))
    let backgrounded = m.snapshot
    let actions = F.actions(m.handle(.timerFired(g1, .stale), now: F.at(30)))
    #expect(actions.count == 1 && actions.allSatisfy(F.isDrop))
    #expect(m.snapshot == backgrounded)
  }

  // MARK: Stream signals

  @Test("S1: opened marks the stream open and starts the stale clock")
  func S1_opened() {
    var m = F.forced(status: .loading(serverStarting: false), stream: .connecting, hasData: false)
    #expect(F.actions(m.handle(.stream(g1, .opened), now: F.at(1))) == [.scheduleTimer(.stale, after: Timing.stale)])
    #expect(m.stream == .open && m.status == .loading(serverStarting: false))

    var closed = F.forced(status: .live, stream: .closed)
    #expect(F.actions(closed.handle(.stream(g1, .opened), now: F.at(1))).allSatisfy(F.isDrop))
    #expect(closed.stream == .closed)
  }

  @Test("S2: a tick is heard, notifies changed views and makes a machine with data live")
  func S2_tick() {
    var starting = F.forced(
      status: .loading(serverStarting: true), stream: .open, hasData: false, lastEventID: "1:1",
      lastIdentities: [.overview: "a", .estate: "e"])
    let tick = LiveTick(identities: ["overview": "b", "alerts": "c", "estate": "e", "engine": "x"])
    let effects = starting.handle(.stream(g1, .tick(id: "1:2", tick)), now: F.at(1))
    #expect(F.actions(effects) == [
      .scheduleTimer(.stale, after: Timing.stale), .notifyViewsChanged([.overview, .alerts]), .cancelTimer(.readRetry),
      .fetch(.overview),
    ])
    #expect(starting.status == .loading(serverStarting: true) && starting.lastHeard == F.at(1))
    #expect(starting.lastEventID == "1:2" && starting.lastIdentities == [.overview: "b", .alerts: "c", .estate: "e"])

    var stale = F.forced(
      status: .stale, stream: .reconnecting, lastHeard: F.at(0), lastEventID: "1:2", lastIdentities: [.overview: "b"])
    let staleEffects = stale.handle(.stream(g1, .tick(id: nil, LiveTick(identities: ["overview": "b"]))), now: F.at(20))
    #expect(F.actions(staleEffects) == [
      .scheduleTimer(.stale, after: Timing.stale), F.transition("stale", "live", "stream"),
    ])
    #expect(stale.state == .live(lastHeard: F.date(20)) && stale.stream == .open && stale.lastEventID == "1:2")
  }

  @Test("S3: a heartbeat counts as heard")
  func S3_heartbeat() {
    var m = F.forced(status: .stale, stream: .open, lastHeard: F.at(0))
    #expect(F.actions(m.handle(.stream(g1, .heartbeat), now: F.at(20))) == [
      .scheduleTimer(.stale, after: Timing.stale), F.transition("stale", "live", "stream"),
    ])
    #expect(m.status == .live && m.lastHeard == F.at(20))

    var noData = F.forced(status: .loading(serverStarting: true), stream: .open, hasData: false)
    #expect(F.actions(noData.handle(.stream(g1, .heartbeat), now: F.at(1))) == [.scheduleTimer(.stale, after: Timing.stale)])
    #expect(noData.status == .loading(serverStarting: true))
  }

  @Test("S4: a server retry sets the failure-retry floor")
  func S4_retry() {
    var m = F.forced(status: .live, lastHeard: F.at(0))
    #expect(m.handle(.stream(g1, .retry(.seconds(3))), now: F.at(1)).isEmpty)
    #expect(m.retryFloor == .seconds(3))
    _ = m.handle(.stream(g1, .retry(.zero)), now: F.at(1))
    #expect(m.retryFloor == ReconnectPolicy.minimumFloor)
  }

  @Test("S5: a server close is a disconnect, the stale timer decides")
  func S5_serverClosed() {
    var m = F.forced(status: .live, stream: .open, lastHeard: F.at(0))
    #expect(m.handle(.stream(g1, .closed(.serverClosed)), now: F.at(2)).isEmpty)
    #expect(m.status == .live && m.stream == .reconnecting && m.disconnectAt == F.at(2))
  }

  @Test("S6: a connection lost mid-stream is a disconnect, not a failure")
  func S6_lost() {
    var m = F.forced(status: .live, stream: .open, lastHeard: F.at(0))
    #expect(m.handle(.stream(g1, .closed(.failed(.unreachable(.lost)))), now: F.at(2)).isEmpty)
    #expect(m.status == .live && m.stream == .reconnecting && m.disconnectAt == F.at(2))
  }

  @Test("S7: a stream decode failure is as a read decode failure")
  func S7_decoding() {
    var m = F.forced(status: .live, stream: .open, lastHeard: F.at(0))
    let effects = m.handle(.stream(g1, .closed(.failed(F.decodeError))), now: F.at(2))
    #expect(F.actions(effects) == [
      .cancelTimer(.stale), .cancelTimer(.readRetry), .cancelTimer(.handshakeWatchdog),
    ] + F.startHandshake(.decodeCheck) + [F.transition("live", "serverUnhealthy", "stream")])
    #expect(m.stream == .reconnecting && m.disconnectAt == F.at(2) && m.handshake == .inFlight(.decodeCheck))
  }

  @Test("S8: a cancelled stream is no longer held")
  func S8_cancelled() {
    var m = F.forced(status: .live, stream: .open, lastHeard: F.at(0))
    #expect(m.handle(.stream(g1, .closed(.cancelled)), now: F.at(2)).isEmpty)
    #expect(m.stream == .closed && m.status == .live)
    var failed = F.forced(status: .live, stream: .reconnecting, lastHeard: F.at(0))
    #expect(failed.handle(.stream(g1, .closed(.failed(.cancelled))), now: F.at(2)).isEmpty)
    #expect(failed.stream == .closed)
  }

  @Test("S9: other stream failures enter the failure state once and keep the instance")
  func S9_failed() {
    var m = F.forced(status: .live, stream: .open, lastHeard: F.at(0))
    let effects = m.handle(.stream(g1, .closed(.failed(.unreachable(.refused)))), now: F.at(2))
    #expect(F.actions(effects) == F.failureTimers() + [F.transition("live", "unreachable", "stream")])
    #expect(m.stream == .reconnecting && m.disconnectAt == F.at(2) && m.state == .unreachable)

    // The next failed reconnect attempt does not re-arm the retry.
    #expect(m.handle(.stream(g1, .closed(.failed(.timeout))), now: F.at(12)).isEmpty)
    #expect(m.disconnectAt == F.at(12) && m.reconnectAttempt == 1)
  }

  // MARK: Timers

  @Test("T1: the stale timer makes live stale")
  func T1_staleFromLive() {
    var m = F.forced(status: .live, lastHeard: F.at(0))
    #expect(F.actions(m.handle(.timerFired(g1, .stale), now: F.at(15))) == [F.transition("live", "stale", "timerFired")])
    #expect(m.state == .stale(lastHeard: F.date(0)))
  }

  @Test("T1a: the stale timer makes loading with data stale")
  func T1a_staleFromLoadingWithData() {
    var m = F.forced(status: .loading(serverStarting: false), lastDataAt: F.at(1))
    #expect(F.actions(m.handle(.timerFired(g1, .stale), now: F.at(15))) == [F.transition("loading", "stale", "timerFired")])
    #expect(m.state == .stale(lastHeard: F.date(1)))
  }

  @Test("T1b: the stale timer re-arms while loading without data")
  func T1b_staleFromLoadingWithoutData() {
    var m = F.forced(status: .loading(serverStarting: true), hasData: false)
    #expect(F.actions(m.handle(.timerFired(g1, .stale), now: F.at(15))) == [.scheduleTimer(.stale, after: Timing.stale)])
    #expect(m.status == .loading(serverStarting: true))
  }

  @Test("T1c: the stale timer does nothing in any other status")
  func T1c_staleOtherwise() {
    for status: ConnectionMachine.Status in [.stale, .failure(.unreachable), .incompatible(.updateApp)] {
      var m = F.forced(status: status, lastHeard: F.at(0))
      let before = m.snapshot
      #expect(m.handle(.timerFired(g1, .stale), now: F.at(15)).isEmpty)
      #expect(m.snapshot == before)
    }
  }

  @Test("T2: the retry timer re-runs the handshake")
  func T2_retry() {
    var m = F.forced(status: .failure(.unreachable), handshake: .none, stream: .reconnecting)
    #expect(F.actions(m.handle(.timerFired(g1, .retry), now: F.at(10))) == F.startHandshake(.retry))
    #expect(m.status == .failure(.unreachable) && m.handshake == .inFlight(.retry))

    var starting = F.forced(status: .loading(serverStarting: true), handshake: .none, stream: .closed, hasData: false)
    #expect(F.actions(starting.handle(.timerFired(g1, .retry), now: F.at(10))) == F.startHandshake(.retry))

    var incompatible = F.forced(status: .incompatible(.updateServer), handshake: .none, stream: .closed)
    #expect(F.actions(incompatible.handle(.timerFired(g1, .retry), now: F.at(10))) == F.startHandshake(.retry))
  }

  @Test("T3: the read-retry timer re-reads the home view while the server starts")
  func T3_readRetry() {
    var m = F.forced(status: .loading(serverStarting: true), hasData: false)
    #expect(F.actions(m.handle(.timerFired(g1, .readRetry), now: F.at(10))) == [.fetch(.overview)])
  }

  @Test("T4: the stream-open timer opens a deferred stream")
  func T4_streamOpen() {
    var m = F.forced(status: .loading(serverStarting: false), stream: .pendingOpen, lastEventID: "2:5")
    #expect(F.actions(m.handle(.timerFired(g1, .streamOpen), now: F.at(10))) == [.openStream(lastEventID: "2:5")])
    #expect(m.stream == .connecting)
  }

  @Test("T5: the handshake watchdog makes an unanswered handshake unreachable")
  func T5_handshakeWatchdog() {
    var m = F.activated()
    let effects = m.handle(.timerFired(g1, .handshakeWatchdog), now: F.at(9))
    #expect(F.actions(effects) == [.cancelHandshake, .log(.handshakeOutcome("timeout"))]
      + F.failureTimers() + [F.transition("loading", "unreachable", "timerFired")])
    #expect(m.state == .unreachable && m.handshake == .none)
    #expect(m.lastFailure == .init(error: .timeout, at: F.at(9), retryAfter: nil))
  }

  @Test("T6: a timer whose guard fails does nothing")
  func T6_guardFails() {
    let cases: [(ConnectionMachine, TimerID)] = [
      (F.forced(status: .live, lastHeard: F.at(0)), .retry),
      (F.forced(status: .loading(serverStarting: true), handshake: .inFlight(.retry), hasData: false), .retry),
      (F.forced(status: .live, lastHeard: F.at(0)), .readRetry),
      (F.forced(status: .loading(serverStarting: true), handshake: .none, hasData: false), .readRetry),
      (F.forced(status: .live, stream: .closed), .streamOpen),
      (F.forced(status: .live, handshake: .none, stream: .pendingOpen), .streamOpen),
      (F.forced(status: .live, handshake: .compatible, lastHeard: F.at(0)), .handshakeWatchdog),
    ]
    for (machine, id) in cases {
      var m = machine
      let before = m.snapshot
      #expect(m.handle(.timerFired(g1, id), now: F.at(20)).isEmpty, "\(id)")
      #expect(m.snapshot == before, "\(id)")
    }
  }

  // MARK: Error mapping

  @Test("Every PulseError has a disposition")
  func errorDispositions() {
    let cases: [(PulseError, ErrorDisposition)] = [
      (.cancelled, .ignore),
      (.notReady, .serverStarting),
      (.unreachable(.dns), .failure(.unreachable)),
      (.unreachable(.lost), .failure(.unreachable)),
      (.timeout, .failure(.unreachable)),
      (.certificateUntrusted, .failure(.certificateNotTrusted)),
      (.nonPulse(.unauthorized(status: 401)), .failure(.unhealthy(.nonPulse))),
      (.server(status: 500, code: .unknown("X_Y"), message: "m", retryAfter: nil),
       .failure(.unhealthy(.api(code: "X_Y", message: "m")))),
      (.bundle(kind: .unknown("odd"), message: "m"), .failure(.unhealthy(.bundle(kind: "odd", message: "m")))),
      (F.decodeError, .decode),
      (.incompatible(.clientTooOld), .incompatible(.updateApp)),
      (.incompatible(.serverTooOld), .incompatible(.updateServer)),
      (.incompatible(.compatible), .incompatible(.updateServer)),
    ]
    for (error, expected) in cases {
      #expect(ConnectionMachine.disposition(of: error) == expected, "\(error)")
    }
  }

  @Test("The machine's sources import no UI, network or timer frameworks", .tags(.sourceScan))
  func machineIsPure() throws {
    let files = ["ConnectionMachine.swift", "ConnectionEvent.swift", "ConnectionEffect.swift"]
    for file in files {
      let text = try SourceTree.read("Packages/PulseApp/Sources/ConnectionStore/\(file)")
      let modules = Set(SourceTree.imports(in: text).map(\.module))
      #expect(modules.isSubset(of: ["Foundation", "PulseKit"]), "\(file): \(modules)")
      for banned in ["DispatchQueue", "DispatchSource", "Task {", "Task.sleep", "Date()", "Date.now", "Clock.now", "clock.now", "Timer."] {
        #expect(!text.contains(banned), "\(file) uses \(banned)")
      }
    }
  }
}
