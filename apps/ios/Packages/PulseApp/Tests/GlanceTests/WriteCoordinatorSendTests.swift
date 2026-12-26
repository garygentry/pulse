import ConnectionStore
import Foundation
import GlanceCore
import PulseKit
import PulseTestSupport
import Testing
@testable import Glance

/// The network half of `WriteCoordinator.perform`: deadline race, mapping, hint effect, re-read and records.
extension WriteCoordinatorTests {
  // MARK: Deadline race

  @Test func latencyPastDeadlineTimesOutAtExactlyTheDeadlineAndCancelsRequest() async {
    let rig = CoordinatorRig()
    rig.client.behavior = .after(.seconds(6), rig.clock, nil)
    let c = rig.coordinator
    let target = rig.target
    let task = Task { await c.perform(.ack(note: nil), on: target, key: .make(), deadline: c.deadline(), origin: .detail) }
    #expect(await rig.clock.waitPatientlyForSleepers(2))
    await rig.clock.advance(by: .milliseconds(3999))
    #expect(c.isInFlight(target, kind: .ack))
    #expect(rig.client.cancelled == 0)
    await rig.clock.advance(by: .milliseconds(1))
    #expect(await task.value == .timedOut)
    #expect(rig.clock.now.offset == .seconds(4))
    #expect(rig.client.calls == 1)
    #expect(rig.client.cancelled == 1)
    #expect(rig.coordinator.lastWrite?.elapsed == .seconds(4))
    await c.backgroundReRead?.value
  }

  @Test func requestWinningCancelsSleeper() async {
    let rig = CoordinatorRig()
    rig.client.behavior = .after(.seconds(1), rig.clock, nil)
    let c = rig.coordinator
    let target = rig.target
    let task = Task { await c.perform(.removeAck, on: target, key: .make(), deadline: c.deadline(), origin: .detail) }
    #expect(await rig.clock.waitPatientlyForSleepers(2))
    await rig.clock.advance(by: .seconds(1))
    let outcome = await task.value
    guard case .applied(let snapshot?) = outcome else {
      Issue.record("expected applied with a snapshot, got \(outcome)")
      return
    }
    #expect(snapshot.alert?.fingerprint == WriteFixtures.fingerprint)
    #expect(rig.clock.sleeperCount == 0)
    #expect(rig.client.cancelled == 0)
  }

  @Test func spentDeadlineTimesOutAndSendsNothing() async {
    let rig = CoordinatorRig()
    rig.client.behavior = .answer(nil)
    let key = IdempotencyKey.make()
    let o = await rig.coordinator.perform(.ack(note: nil), on: rig.target, key: key, deadline: rig.spent,
                                          origin: .detail)
    #expect(o == .timedOut)
    #expect(rig.client.calls == 0)
    #expect(rig.client.alertsCalls == 0)
    #expect(rig.coordinator.backgroundReRead == nil)
    #expect(rig.coordinator.lastWrite?.outcome == "timedOut")
  }

  @Test func cancelledMapsToTimedOut() async {
    let rig = CoordinatorRig()
    rig.client.behavior = .answer(.cancelled)
    let c = rig.coordinator
    let o = await c.perform(.ack(note: nil), on: rig.target, key: .make(), deadline: c.deadline(), origin: .detail)
    #expect(o == .timedOut)
    #expect(rig.client.calls == 1)
    await c.backgroundReRead?.value
    #expect(rig.client.alertsCalls == 1)
  }

  @Test func clientTimeoutIsMaxOfHalfSecondAndRemaining() async {
    let rig = CoordinatorRig()
    rig.client.behavior = .answer(nil)
    let c = rig.coordinator
    // Full budget: the remaining 4 s.
    _ = await c.perform(.ack(note: nil), on: rig.target, key: .make(), deadline: c.deadline(), origin: .detail)
    // 2 s left.
    let two = c.deadline(after: .seconds(2))
    _ = await c.perform(.ack(note: nil), on: rig.target, key: .make(), deadline: two, origin: .detail)
    // 0.3 s left: floored to 0.5 s.
    let short = c.deadline()
    await rig.clock.advance(by: .milliseconds(3700))
    _ = await c.perform(.ack(note: nil), on: rig.target, key: .make(), deadline: short, origin: .detail)
    #expect(rig.client.recorded.map(\.timeout) == [.seconds(4), .seconds(2), .milliseconds(500)])
  }

  @Test func sameKeyPassedThroughOnRetry() async {
    let rig = CoordinatorRig()
    rig.client.behavior = .answer(.unreachable(.offline))
    let c = rig.coordinator
    let key = IdempotencyKey.make()
    let write = rig.validSilence
    let first = await c.perform(write, on: rig.target, key: key, deadline: c.deadline(), origin: .notificationAction)
    #expect(first == .unreachable)
    await c.backgroundReRead?.value
    rig.client.behavior = .answer(nil)
    let retried = try? #require(c.attemptedWrite(for: key))
    #expect(retried == write)
    _ = await c.perform(retried ?? write, on: rig.target, key: key, deadline: c.deadline(), origin: .detail)
    let calls = rig.client.recorded
    #expect(calls.map(\.key) == [key, key])
    #expect(calls[0].silence == calls[1].silence)
    // endsAt is sent as an ISO-8601 UTC timestamp truncated to the millisecond.
    #expect(calls[0].silence?.endsAt == WireTimestamp(rig.wall.now.addingTimeInterval(3600)))
    #expect(calls[0].silence?.rationale == "Planned maintenance window")
  }

  // MARK: Re-read

  @Test func appliedAwaitsReReadUpToDeadlinePlusHalfSecond() async {
    // A slow read is abandoned at deadline + 0.5 s; the write is still applied.
    let rig = CoordinatorRig()
    rig.client.behavior = .answer(nil)
    rig.client.alertsBehavior = .after(.seconds(10), rig.clock, .success(WriteFixtures.payload()))
    let c = rig.coordinator
    let target = rig.target
    let task = Task { await c.perform(.ack(note: nil), on: target, key: .make(), deadline: c.deadline(), origin: .detail) }
    // The send and the re-read race on the global pool; under a full parallel run it can lag the main actor's yields.
    #expect(await rig.clock.waitPatientlyForSleepers(2))
    await rig.clock.advance(by: .milliseconds(4499))
    #expect(c.isInFlight(target, kind: .ack))
    await rig.clock.advance(by: .milliseconds(1))
    #expect(await task.value == .applied(nil))
    #expect(rig.clock.now.offset == .milliseconds(4500))
    #expect(c.readAfterWrite.isEmpty)
    #expect(c.lastWrite?.outcome == "applied")

    // A read inside the window fills the snapshot.
    let fast = CoordinatorRig()
    fast.client.behavior = .answer(nil)
    let acked = WriteFixtures.payload(alerts: [WriteFixtures.alert(ackBy: "Example Operator")])
    fast.client.alertsBehavior = .after(.milliseconds(300), fast.clock, .success(acked))
    let fc = fast.coordinator
    let ft = fast.target
    let fastTask = Task { await fc.perform(.ack(note: nil), on: ft, key: .make(), deadline: fc.deadline(), origin: .detail) }
    #expect(await fast.clock.waitPatientlyForSleepers(2))
    await fast.clock.advance(by: .milliseconds(300))
    let outcome = await fastTask.value
    guard case .applied(let snapshot?) = outcome else {
      Issue.record("expected a snapshot, got \(outcome)")
      return
    }
    #expect(snapshot.alert?.ack?.by == "Example Operator")
    #expect(snapshot.readAt == fast.wall.now)
    #expect(fc.readAfterWrite[AlertKey(server: fast.push, fingerprint: WriteFixtures.fingerprint)] == snapshot)
  }

  @Test func failureAlsoReReads() async {
    let rig = CoordinatorRig()
    let refusal = PulseError.server(status: 409, code: .known(.invalidRequest), message: "m", retryAfter: nil,
                                    reason: "alert-not-firing")
    rig.client.behavior = .answer(refusal)
    let c = rig.coordinator
    let o = await c.perform(.ack(note: nil), on: rig.target, key: .make(), deadline: c.deadline(), origin: .detail)
    #expect(o == .failed(.alertNotFiring))
    let reRead = try? #require(c.backgroundReRead)
    await reRead?.value
    #expect(rig.client.alertsCalls == 1)
    #expect(c.readAfterWrite[AlertKey(server: rig.push, fingerprint: WriteFixtures.fingerprint)] != nil)
  }

  @Test func staleActiveStoreFallsBackToAlertsCall() async {
    let rig = CoordinatorRig()
    rig.client.behavior = .answer(nil)
    let session = FakeAlertsSession(serverID: rig.push)
    let storePayload = WriteFixtures.payload(alerts: [WriteFixtures.alert(ackBy: "From the store")])
    // The store's value was requested before the write.
    session.alertsValue = (storePayload, rig.wall.now.addingTimeInterval(-10))
    rig.session = session
    let clientPayload = WriteFixtures.payload(alerts: [WriteFixtures.alert(ackBy: "From the call")])
    rig.client.alertsBehavior = .answer(.success(clientPayload))
    let c = rig.coordinator
    let o = await c.perform(.ack(note: nil), on: rig.target, key: .make(), deadline: c.deadline(), origin: .detail)
    guard case .applied(let snapshot?) = o else {
      Issue.record("expected a snapshot, got \(o)")
      return
    }
    #expect(session.refreshes == 1)
    #expect(rig.client.alertsCalls == 1)
    #expect(snapshot.alert?.ack?.by == "From the call")

    // A store value requested at or after the write finished is used and no call is made.
    let fresh = CoordinatorRig()
    fresh.client.behavior = .answer(nil)
    let freshSession = FakeAlertsSession(serverID: fresh.push)
    freshSession.onRefresh = (storePayload, fresh.wall.now)
    fresh.session = freshSession
    let fo = await fresh.coordinator.perform(.ack(note: nil), on: fresh.target, key: .make(),
                                             deadline: fresh.coordinator.deadline(), origin: .detail)
    guard case .applied(let freshSnapshot?) = fo else {
      Issue.record("expected a snapshot, got \(fo)")
      return
    }
    #expect(freshSession.refreshes == 1)
    #expect(fresh.client.alertsCalls == 0)
    #expect(freshSnapshot.alert?.ack?.by == "From the store")

    // A session on another server is never consulted.
    let other = CoordinatorRig()
    other.client.behavior = .answer(nil)
    let otherSession = FakeAlertsSession(serverID: other.other)
    other.session = otherSession
    _ = await other.coordinator.perform(.ack(note: nil), on: other.target, key: .make(),
                                        deadline: other.coordinator.deadline(), origin: .detail)
    #expect(otherSession.refreshes == 0)
    #expect(other.client.alertsCalls == 1)
  }

  @Test func snapshotSilencesFollowSilencedByOrder() async {
    let rig = CoordinatorRig()
    rig.client.behavior = .answer(nil)
    let alert = WriteFixtures.alert(silencedBy: ["s2", "missing", "s1"])
    let payload = WriteFixtures.payload(alerts: [WriteFixtures.alert("0000000000000009"), alert],
                                        silences: [WriteFixtures.silence("s1"), WriteFixtures.silence("s3"),
                                                   WriteFixtures.silence("s2")])
    rig.client.alertsBehavior = .answer(.success(payload))
    let c = rig.coordinator
    let o = await c.perform(rig.validSilence, on: rig.target, key: .make(), deadline: c.deadline(), origin: .detail)
    guard case .applied(let snapshot?) = o else {
      Issue.record("expected a snapshot, got \(o)")
      return
    }
    #expect(snapshot.alert == alert)
    #expect(snapshot.silences.map(\.id) == ["s2", "s1"])

    // The alert is gone after the write: no alert, no silences.
    let gone = CoordinatorRig()
    gone.client.behavior = .answer(nil)
    gone.client.alertsBehavior = .answer(.success(WriteFixtures.payload(alerts: [], silences: [WriteFixtures.silence("s1")])))
    let go = await gone.coordinator.perform(.removeAck, on: gone.target, key: .make(),
                                            deadline: gone.coordinator.deadline(), origin: .detail)
    #expect(go == .applied(AlertSnapshotAfterWrite(alert: nil, silences: [], readAt: gone.wall.now)))
  }

  @Test func reReadFailureKeepsOutcomeAndLogs() async {
    let rig = CoordinatorRig()
    rig.client.behavior = .answer(nil)
    rig.client.alertsBehavior = .answer(.failure(.unreachable(.lost)))
    let c = rig.coordinator
    let o = await c.perform(.ack(note: nil), on: rig.target, key: .make(), deadline: c.deadline(), origin: .detail)
    #expect(o == .applied(nil))
    #expect(rig.client.alertsCalls == 1)
    #expect(c.readAfterWrite.isEmpty)
    #expect(c.lastWrite?.outcome == "applied")
    #expect(c.lastRecord?.outcome == .applied(nil))
    // The failure is logged as `glance.write.reread.failed error=<logName>` (catalogued in LogCatalogTests).
    #expect(PulseError.unreachable(.lost).logName == "unreachable.lost")
  }

  // MARK: Hints and records

  @Test func everyOutcomeRecordedOnHints() async {
    let rig = CoordinatorRig()
    let c = rig.coordinator
    var expected: [WriteOutcome] = []
    func run(_ write: AlertWrite, _ deadline: WriteDeadline? = nil) async {
      let o = await c.perform(write, on: rig.target, key: .make(), deadline: deadline ?? c.deadline(),
                              origin: .detail)
      expected.append(o)
      await c.backgroundReRead?.value
    }
    rig.client.behavior = .answer(nil)
    await run(.ack(note: nil))
    rig.client.behavior = .answer(.unreachable(.offline))
    await run(.ack(note: nil))
    rig.client.behavior = .answer(.timeout)
    await run(.removeAck)
    await run(.ack(note: nil), rig.spent)
    await run(.expireSilence(id: "", reason: nil))
    rig.client.behavior = .answer(.server(status: 404, code: .known(.invalidRequest), message: "m", retryAfter: nil,
                                          reason: "silence-gone"))
    await run(.expireSilence(id: "s1", reason: nil))
    rig.credentials.pushServer = nil
    await run(.ack(note: nil))

    #expect(expected.count == 7)
    // The applied outcome reaches the hint store before its re-read fills the snapshot.
    #expect(rig.hints.recorded.map { WriteCoordinator.outcomeName($0.0) } == expected.map(WriteCoordinator.outcomeName))
    #expect(rig.hints.recorded.allSatisfy { $0.1 == rig.push })
    #expect(expected[0] != .timedOut)
    #expect(expected[1] == .unreachable)
    #expect(expected[2] == .timedOut)
    #expect(expected[4] == .invalid(.silenceID))
    #expect(expected[5] == .failed(.silenceGone))
    #expect(expected[6] == .notPermitted(.pushOff))
  }

  /// Refusals whose hint effect hides writes until the next handshake.
  static let hintEffectCases: [(String, PulseError, WriteDenial)] = [
    ("untrusted-identity", .server(status: 403, code: .known(.invalidRequest), message: "m", retryAfter: nil,
                                   reason: "untrusted-identity"), .refused(.untrustedIdentity)),
    ("device-unauthorized", .server(status: 401, code: .known(.unauthorized), message: "m", retryAfter: nil,
                                    reason: "device-unauthorized"), .refused(.deviceUnauthorized)),
    ("capability-false", .server(status: 403, code: .known(.invalidRequest), message: "m", retryAfter: nil,
                                 reason: "capability-false"), .refused(.capabilityFalse)),
    ("write-path-degraded", .server(status: 503, code: .known(.invalidRequest), message: "m", retryAfter: nil,
                                    reason: "write-path-degraded"), .refused(.writePathDegraded)),
    ("crossOrigin", .server(status: 403, code: .known(.invalidRequest), message: "m", retryAfter: nil,
                            reason: "cross-origin"), .crossOrigin),
    ("proxyRefused", .nonPulse(.unauthorized(status: 401)), .proxyRefused),
  ]

  @Test(arguments: 0..<6)
  func hintEffectOutcomesChangeTheHint(_ index: Int) async {
    let (name, error, denial) = Self.hintEffectCases[index]
    let rig = CoordinatorRig()
    rig.client.behavior = .answer(error)
    let c = rig.coordinator
    #expect(c.availability(for: rig.target).ack, "\(name)")
    let o = await c.perform(.ack(note: nil), on: rig.target, key: .make(), deadline: c.deadline(), origin: .detail)
    #expect(o.hintEffect == denial, "\(name)")
    #expect(rig.hints.recorded.count == 1, "\(name)")
    #expect(c.availability(for: rig.target) == WriteAvailability(ack: false, silence: false, reason: denial), "\(name)")
    // The next write is refused locally: nothing more is sent.
    let next = await c.perform(.ack(note: nil), on: rig.target, key: .make(), deadline: c.deadline(), origin: .detail)
    #expect(next == .notPermitted(.unavailable(denial)), "\(name)")
    #expect(rig.client.calls == 1, "\(name)")
    await c.backgroundReRead?.value
  }

  @Test func lastWriteAndLastRecordUseValueFreeNames() async {
    let rig = CoordinatorRig()
    let c = rig.coordinator
    rig.client.behavior = .answer(.server(status: 401, code: .known(.unauthorized), message: "m", retryAfter: nil,
                                          reason: "device-unauthorized"))
    let note = "private note text"
    let o = await c.perform(.ack(note: note), on: rig.target, key: .make(), deadline: c.deadline(),
                            origin: .notificationAction)
    #expect(o == .refused(.server(.deviceUnauthorized)))
    let last = try? #require(c.lastWrite)
    #expect(last?.outcome == "refused.device-unauthorized")
    #expect(last?.kind == .ack)
    #expect(last?.origin == .notificationAction)
    #expect(last?.server == rig.push)
    #expect(last?.at == rig.wall.now)
    #expect(c.lastWriteByServer[rig.push] == last)
    #expect(c.lastRecord == GlanceWriteRecord(server: GlanceServerKey(rig.push), fingerprint: WriteFixtures.fingerprint,
                                              kind: .ack, origin: .notificationAction, outcome: o, at: rig.wall.now))
    #expect(!(last?.outcome.contains(note) ?? true))

    // A write to another server keeps both entries; `lastWrite` follows the newest.
    let other = AlertWriteTarget(server: rig.other, fingerprint: WriteFixtures.fingerprint, alertName: nil)
    _ = await c.perform(.removeAck, on: other, key: .make(), deadline: c.deadline(), origin: .liveActivity)
    #expect(c.lastWrite?.outcome == "notPermitted.notPushServer")
    #expect(c.lastWriteByServer[rig.other]?.outcome == "notPermitted.notPushServer")
    #expect(c.lastWriteByServer[rig.push]?.outcome == "refused.device-unauthorized")
    #expect(c.lastRecord?.server == GlanceServerKey(rig.other))
    await c.backgroundReRead?.value

    // The name table.
    let snapshot = AlertSnapshotAfterWrite(alert: nil, silences: [], readAt: rig.wall.now)
    let names: [(WriteOutcome, String)] = [
      (.applied(snapshot), "applied"), (.applied(nil), "applied"), (.alreadyInFlight, "alreadyInFlight"),
      (.timedOut, "timedOut"), (.unreachable, "unreachable"),
      (.refused(.server(.writePathDegraded)), "refused.write-path-degraded"),
      (.refused(.crossOrigin), "refused.crossOrigin"), (.refused(.proxy), "refused.proxy"),
      (.notPermitted(.noDevice), "notPermitted.noDevice"), (.notPermitted(.pushOff), "notPermitted.pushOff"),
      (.notPermitted(.notPushServer), "notPermitted.notPushServer"),
      (.notPermitted(.unavailable(.crossOrigin)), "notPermitted.unavailable"),
      (.failed(.alertNotFiring), "failed.alertNotFiring"), (.failed(.silenceGone), "failed.silenceGone"),
      (.failed(.conflict), "failed.conflict"), (.failed(.invalidRequest), "failed.invalidRequest"),
      (.failed(.server), "failed.server"), (.failed(.handler), "failed.handler"),
      (.failed(.upstreamTimeout), "failed.upstreamTimeout"), (.invalid(.rationaleTooShort), "invalid.rationaleTooShort"),
    ]
    for (outcome, name) in names {
      #expect(WriteCoordinator.outcomeName(outcome) == name)
    }
  }

  @Test func alreadyInFlightNotRecorded() async {
    let rig = CoordinatorRig()
    let c = rig.coordinator
    let target = rig.target
    let first = Task { await c.perform(.ack(note: nil), on: target, key: .make(), deadline: c.deadline(), origin: .detail) }
    #expect(await rig.clock.waitPatientlyForSleepers(1))
    let second = await c.perform(.ack(note: nil), on: target, key: .make(), deadline: c.deadline(), origin: .detail)
    #expect(second == .alreadyInFlight)
    #expect(c.lastWrite == nil)
    #expect(c.lastRecord == nil)
    #expect(rig.hints.recorded.isEmpty)
    await rig.clock.advance(by: .seconds(5))
    #expect(await first.value == .timedOut)
    #expect(c.lastWrite?.outcome == "timedOut")
    #expect(rig.hints.recorded.map(\.0) == [.timedOut])
    #expect(rig.client.calls == 1)
    await c.backgroundReRead?.value
  }
}

extension TestClock {
  /// `waitForSleepers`, also giving the global pool real time between yield bursts, for sleepers registered by work
  /// that runs off the main actor (task-group children) while a full parallel test run keeps the pool busy.
  func waitPatientlyForSleepers(_ count: Int, attempts: Int = 300) async -> Bool {
    for _ in 0..<attempts {
      if await waitForSleepers(count, maxYields: 1_000) { return true }
      try? await Task.sleep(for: .milliseconds(10))
    }
    return await waitForSleepers(count)
  }
}

/// The re-read's limits, and the key a retry uses.
extension WriteCoordinatorTests {
  /// A response that arrives after the write can still have been requested, and read, before it.
  @Test func valueRequestedBeforeTheWriteIsNotUsed() async {
    let rig = CoordinatorRig()
    rig.client.behavior = .answer(nil)
    let session = FakeAlertsSession(serverID: rig.push)
    session.onRefresh = (WriteFixtures.payload(), rig.wall.now.addingTimeInterval(-0.1))
    rig.session = session
    rig.client.alertsBehavior = .answer(.success(WriteFixtures.payload(alerts: [WriteFixtures.alert(ackBy: "From the call")])))
    let c = rig.coordinator
    let outcome = await c.perform(.ack(note: nil), on: rig.target, key: .make(), deadline: c.deadline(), origin: .detail)
    guard case .applied(let snapshot?) = outcome else {
      Issue.record("expected a snapshot, got \(outcome)")
      return
    }
    #expect(snapshot.alert?.ack?.by == "From the call")
  }

  /// The session's refresh ignores its caller's cancellation, so the time limit must not wait for it.
  @Test func hungSessionRefreshEndsAtTheReReadLimit() async {
    let rig = CoordinatorRig()
    rig.client.behavior = .answer(nil)
    let session = FakeAlertsSession(serverID: rig.push)
    session.hangs = true
    rig.session = session
    let c = rig.coordinator
    let target = rig.target
    let task = Task { await c.perform(.ack(note: nil), on: target, key: .make(), deadline: c.deadline(), origin: .detail) }
    #expect(await rig.clock.waitPatientlyForSleepers(1))
    while !session.isHanging { await Task.yield() }
    await rig.clock.advance(by: GlanceTiming.writeDeadline + WriteCoordinator.reReadGrace)
    #expect(await task.value == .applied(nil))
    #expect(!c.isInFlight(target, kind: .ack))
    #expect(session.isHanging)
    session.release()
  }

  /// A server that keeps results by key answers a repeated key with the stored failure.
  @Test func retryAfterAStoredFailureReachesTheServerAgain() async {
    let rig = CoordinatorRig()
    rig.client.behavior = .answer(PulseError.server(status: 502, code: .known(.internalError), message: "m",
                                                    retryAfter: nil, reason: "upstream-transport"))
    rig.client.replaysByKey = true
    let wall = rig.wall
    let model = AlertWriteControlsModel(target: rig.target, coordinator: rig.coordinator, now: { wall.now },
                                        announce: { _ in })
    let key = IdempotencyKey.make()
    #expect(await model.submit(.ack(note: "n"), key: key) == .failed(.handler))
    // The outage is over.
    rig.client.behavior = .answer(nil)
    model.retry(.ack)
    guard case .applied? = await model.lastSubmit?.value else {
      Issue.record("the retry was answered with the stored failure")
      return
    }
    #expect(rig.client.recorded.map(\.note) == ["n", "n"])
  }

  @Test func freshRetryKeyRemembersTheBody() async {
    let rig = CoordinatorRig()
    rig.client.behavior = .answer(PulseError.server(status: 502, code: .known(.internalError), message: "m",
                                                    retryAfter: nil, reason: "write-failed"))
    let c = rig.coordinator
    let key = IdempotencyKey.make()
    let write = rig.validSilence
    let outcome = await c.perform(write, on: rig.target, key: key, deadline: c.deadline(), origin: .notificationAction)
    let next = c.retryKey(after: outcome, sent: key)
    #expect(next != key)
    #expect(c.attemptedWrite(for: next) == write)
    #expect(c.retryKey(after: .timedOut, sent: key) == key)
  }
}
