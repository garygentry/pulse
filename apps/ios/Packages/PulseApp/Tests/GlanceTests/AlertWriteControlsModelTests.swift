import ConnectionStore
import Foundation
import GlanceCore
import MonitoringCore
import PulseKit
import PulseTestSupport
import Testing
@testable import Glance

/// VoiceOver announcements posted by a model.
@MainActor
final class AnnouncementLog {
  var texts: [String] = []
}

@MainActor
private func makeModel(_ rig: CoordinatorRig, target: AlertWriteTarget? = nil,
                       log: AnnouncementLog? = nil) -> AlertWriteControlsModel {
  let wall = rig.wall
  let log = log ?? AnnouncementLog()
  return AlertWriteControlsModel(target: target ?? rig.target, coordinator: rig.coordinator, now: { wall.now },
                                 announce: { log.texts.append($0) })
}

private let unauthorized = PulseError.server(status: 401, code: .known(.unauthorized), message: "m", retryAfter: nil,
                                             reason: "device-unauthorized")

@MainActor
struct AlertWriteControlsModelTests {
  @Test func pendingDisablesControl() async {
    let rig = CoordinatorRig()
    rig.client.behavior = .after(.seconds(1), rig.clock, nil)
    let model = makeModel(rig)
    #expect(!model.isPending(.ack))
    model.acknowledge()
    #expect(await rig.clock.waitPatientlyForSleepers(2))
    #expect(model.isPending(.ack))
    #expect(model.phases[.ack] == .pending)
    #expect(!model.isPending(.removeAck))
    // A second tap while in flight is refused and leaves the control pending.
    let second = await model.submit(.ack(note: nil), key: .make())
    #expect(second == .alreadyInFlight)
    #expect(model.phases[.ack] == .pending)
    await rig.clock.advance(by: .seconds(1))
    _ = await model.lastSubmit?.value
    #expect(!model.isPending(.ack))
    #expect(rig.client.calls == 1)
  }

  @Test func appliedShowsServerStateFromSnapshot() async throws {
    let rig = CoordinatorRig()
    rig.client.behavior = .answer(nil)
    rig.client.alertsBehavior = .answer(.success(WriteFixtures.payload(alerts: [WriteFixtures.alert(ackBy: "user-0002")])))
    let log = AnnouncementLog()
    let model = makeModel(rig, log: log)
    model.note = "Looking into it"
    model.isNoteExpanded = true
    model.acknowledge()
    let outcome = await model.lastSubmit?.value
    guard case .applied(let snapshot?)? = outcome else {
      Issue.record("expected applied with a snapshot, got \(String(describing: outcome))")
      return
    }
    // The shown state is the re-read's acknowledger, not anything from the request.
    let expectedAt = try #require(WireTimestamp("2026-01-01T00:00:00.000Z").date)
    #expect(model.phases[.ack] == .result(.acknowledgedBy("user-0002", at: expectedAt)))
    #expect(model.phases[.ack] == .result(.make(.ack, .ack(note: "Looking into it"), snapshot)))
    #expect(model.note.isEmpty)
    #expect(!model.isNoteExpanded)
    #expect(rig.client.recorded.first?.note == "Looking into it")
    #expect(log.texts.count == 1)
    #expect(log.texts.first?.contains("user-0002") == true)

    // The server says it is still not acknowledged: that is what is shown.
    rig.client.alertsBehavior = .answer(.success(WriteFixtures.payload(alerts: [WriteFixtures.alert()])))
    await model.submit(.ack(note: nil), key: .make())
    #expect(model.phases[.ack] == .result(.notAcknowledged))

    // A silence result comes from the snapshot's silences.
    let silenced = WriteFixtures.payload(alerts: [WriteFixtures.alert(silencedBy: ["s1"])],
                                         silences: [WriteFixtures.silence("s1")])
    rig.client.alertsBehavior = .answer(.success(silenced))
    await model.submit(rig.validSilence, key: .make())
    let end = try #require(WireTimestamp("2026-01-01T01:00:00.000Z").date)
    #expect(model.phases[.silence] == .result(.silencedUntil(end)))

    // The alert left the list.
    rig.client.alertsBehavior = .answer(.success(WriteFixtures.payload(alerts: [])))
    await model.submit(.removeAck, key: .make())
    #expect(model.phases[.removeAck] == .result(.noLongerActive))
  }

  @Test func appliedNilSnapshotIsAppliedRefreshing() async {
    let rig = CoordinatorRig()
    rig.client.behavior = .answer(nil)
    rig.client.alertsBehavior = .answer(.failure(.unreachable(.lost)))
    let model = makeModel(rig)
    let outcome = await model.submit(.ack(note: nil), key: .make())
    #expect(outcome == .applied(nil))
    #expect(model.phases[.ack] == .result(.appliedRefreshing))
    let line = model.statusLine(.ack, clock: .utc)
    #expect(line?.text == "Done. Refreshing the alert…")
    #expect(line?.tone == .ok)
    #expect(AlertWriteControlsModel.ResultText.make(.silence, rig.validSilence, nil) == .appliedRefreshing)
  }

  @Test func failureKeepsRetryKey() async {
    let rig = CoordinatorRig()
    rig.client.behavior = .answer(.unreachable(.offline))
    let model = makeModel(rig)
    let key = IdempotencyKey.make()
    let outcome = await model.submit(.ack(note: "n"), key: key)
    #expect(outcome == .unreachable)
    #expect(model.phases[.ack] == .failed(outcome: .unreachable, retry: .resend(.ack(note: "n"), key)))
    await rig.coordinator.backgroundReRead?.value
    rig.client.behavior = .answer(nil)
    model.retry(.ack)
    _ = await model.lastSubmit?.value
    #expect(rig.client.recorded.map(\.key) == [key, key])
    #expect(rig.client.recorded.last?.note == "n")
    guard case .result? = model.phases[.ack] else {
      Issue.record("expected a result after the retry, got \(String(describing: model.phases[.ack]))")
      return
    }
    // Dismiss hides a failure only.
    model.dismissFailure(.ack)
    #expect(model.phases[.ack] != nil)
  }

  @Test func failureStaysVisibleAfterHintHidesControls() async {
    let rig = CoordinatorRig()
    rig.client.behavior = .answer(unauthorized)
    let log = AnnouncementLog()
    let model = makeModel(rig, log: log)
    #expect(model.availability.ack)
    let key = IdempotencyKey.make()
    let outcome = await model.submit(.ack(note: nil), key: key)
    #expect(outcome == .refused(.server(.deviceUnauthorized)))
    // The hint now hides the controls …
    #expect(!model.availability.ack)
    #expect(!model.availability.silence)
    // … and the refusal is still shown, with its copy and retry.
    #expect(model.phases[.ack] == .failed(outcome: outcome, retry: .resend(.ack(note: nil), key)))
    let line = model.statusLine(.ack, clock: .utc)
    #expect(line?.text == "This iPhone is no longer paired with Example")
    #expect(log.texts == ["This iPhone is no longer paired with Example"])
    model.dismissFailure(.ack)
    #expect(model.phases[.ack] == nil)
    await rig.coordinator.backgroundReRead?.value
  }

  @Test func invalidAndNotPermittedHaveNoRetry() async {
    let rig = CoordinatorRig()
    rig.client.behavior = .answer(nil)
    let model = makeModel(rig)
    let short = AlertWrite.silence(matchers: [SilenceMatcherInput(name: "alertname", value: "ExampleHostDown")],
                                   endsAt: rig.wall.now.addingTimeInterval(3600), rationale: "short")
    await model.submit(short, key: .make())
    #expect(model.phases[.silence] == .failed(outcome: .invalid(.rationaleTooShort), retry: nil))
    rig.credentials.pushServer = nil
    await model.submit(.ack(note: nil), key: .make())
    #expect(model.phases[.ack] == .failed(outcome: .notPermitted(.pushOff), retry: nil))
    model.retry(.ack)
    #expect(model.lastSubmit == nil)
    #expect(rig.client.calls == 0)
  }

  // MARK: Pending retries

  @Test func retryPendingResendsKnownBodyWithPendingKey() async {
    let rig = CoordinatorRig()
    let c = rig.coordinator
    rig.client.behavior = .answer(.unreachable(.offline))
    let key = IdempotencyKey.make()
    let write = rig.validSilence
    _ = await c.perform(write, on: rig.target, key: key, deadline: c.deadline(), origin: .notificationAction)
    await c.backgroundReRead?.value
    c.setPendingRetry(PendingRetry(key: key, action: .silence, at: rig.wall.now), server: rig.push,
                      fingerprint: rig.target.fingerprint)
    let model = makeModel(rig)
    #expect(model.pendingRetry?.key == key)
    #expect(model.pendingRetryPlan == .resend(write, key))
    rig.client.behavior = .answer(nil)
    #expect(model.retryPending() == .resend(write, key))
    #expect(model.pendingRetry == nil)
    _ = await model.lastSubmit?.value
    #expect(rig.client.recorded.map(\.key) == [key, key])
    #expect(rig.client.recorded.last?.kind == .silence)
    #expect(rig.client.recorded.last?.silence == rig.client.recorded.first?.silence)
  }

  @Test func retryPendingRebuildsAckWithNilNote() async {
    let rig = CoordinatorRig()
    rig.client.behavior = .answer(nil)
    let key = IdempotencyKey.make()
    rig.coordinator.setPendingRetry(PendingRetry(key: key, action: .ack, at: rig.wall.now), server: rig.push,
                                    fingerprint: rig.target.fingerprint)
    let model = makeModel(rig)
    #expect(model.retryPending() == .resend(.ack(note: nil), key))
    _ = await model.lastSubmit?.value
    #expect(rig.client.recorded.count == 1)
    #expect(rig.client.recorded.first?.kind == .ack)
    #expect(rig.client.recorded.first?.key == key)
    #expect(rig.client.recorded.first?.note == nil)
    #expect(model.pendingRetry == nil)

    // A remove-ack is rebuilt exactly.
    let removeKey = IdempotencyKey.make()
    rig.coordinator.setPendingRetry(PendingRetry(key: removeKey, action: .removeAck, at: rig.wall.now),
                                    server: rig.push, fingerprint: rig.target.fingerprint)
    #expect(model.retryPending() == .resend(.removeAck, removeKey))
    _ = await model.lastSubmit?.value
    #expect(rig.client.recorded.last?.kind == .removeAck)
    #expect(rig.client.recorded.last?.key == removeKey)
  }

  @Test(arguments: [AlertWriteKind.silence, .expireSilence])
  func retryPendingUnknownSilenceIsSilenceAgain(_ action: AlertWriteKind) async {
    let rig = CoordinatorRig()
    rig.client.behavior = .answer(nil)
    rig.coordinator.setPendingRetry(PendingRetry(key: .make(), action: action, at: rig.wall.now), server: rig.push,
                                    fingerprint: rig.target.fingerprint)
    let model = makeModel(rig)
    #expect(model.pendingRetryPlan == .silenceAgain)
    #expect(model.retryPending() == .silenceAgain)
    #expect(model.pendingRetry == nil)
    #expect(model.lastSubmit == nil)
    #expect(rig.client.calls == 0)
    // Silence again opens the form, which mints its own key.
    model.openSilenceForm(alert: WriteFixtures.alert(), clock: .utc)
    #expect(model.silenceForm != nil)
  }

  // MARK: No alertname, expire

  @Test func noAlertnameDisablesSilenceAndKeepsAcknowledge() async {
    let rig = CoordinatorRig()
    rig.client.behavior = .answer(nil)
    for labels in [["host": "host-01.example.com"], ["alertname": "", "host": "host-01.example.com"]] {
      let alert = ActiveAlert(ack: nil, annotations: [:], fingerprint: WriteFixtures.fingerprint, group: nil,
                              historyRef: nil, inhibitedBy: [], labels: labels, name: "ExampleHostDown",
                              receivers: [], severity: "critical", silencedBy: [],
                              startsAt: "2026-01-01T00:00:00.000Z", state: .known(.firing), target: nil)
      let target = AlertWriteTarget(alert: alert, server: rig.push)
      #expect(target.alertName == nil)
      let model = makeModel(rig, target: target)
      #expect(model.availability.silence)
      #expect(!model.canSilence)
      #expect(model.silenceDisabledText == "This alert has no alertname label, so it can't be silenced here")
      model.openSilenceForm(alert: alert, clock: .utc)
      #expect(model.silenceForm == nil)
      // Acknowledge is unaffected.
      #expect(model.availability.ack)
      model.acknowledge()
      let outcome = await model.lastSubmit?.value
      guard case .applied? = outcome else {
        Issue.record("expected applied, got \(String(describing: outcome))")
        return
      }
    }
    // With an alertname the form opens and nothing is disabled.
    let model = makeModel(rig)
    #expect(model.canSilence)
    #expect(model.silenceDisabledText == nil)
    model.openSilenceForm(alert: WriteFixtures.alert(), clock: .utc)
    #expect(model.silenceForm?.target == rig.target)
  }

  @Test func expireReasonOptionalButValidatedWhenPresent() async throws {
    let rig = CoordinatorRig()
    let model = makeModel(rig)
    model.openExpire(WriteFixtures.silence("s1"))
    let expire = try #require(model.expiring)
    #expect(expire.id == "s1")
    #expect(expire.silence == WriteFixtures.silence("s1"))
    #expect(expire.rules.isEmpty)
    #expect(expire.canConfirm)
    // The server takes 0–500 code points for an expire reason: there is no minimum.
    expire.reason = "short"
    #expect(expire.rules.isEmpty)
    #expect(expire.canConfirm)
    expire.reason = String(repeating: "x", count: 501)
    #expect(expire.rules == [.rationaleTooLong])
    #expect(!expire.canConfirm)
    expire.confirm()
    #expect(expire.lastSubmit == nil)
    expire.reason = "Done\tnow"
    #expect(expire.rules == [.rationaleControlCharacters])
    #expect(!expire.canConfirm)
    expire.reason = "   "
    #expect(expire.rules.isEmpty)
    expire.reason = "Maintenance finished early"
    #expect(expire.rules.isEmpty)

    // A failure stays on the sheet; Retry reuses the key.
    rig.client.behavior = .answer(.unreachable(.offline))
    expire.confirm()
    #expect(!expire.canConfirm)
    _ = await expire.lastSubmit?.value
    guard case .failed(.unreachable, .resend(let write, let key)?) = expire.phase else {
      Issue.record("expected a failed phase with a retry, got \(expire.phase)")
      return
    }
    #expect(write == .expireSilence(id: "s1", reason: "Maintenance finished early"))
    #expect(model.expiring != nil)
    await rig.coordinator.backgroundReRead?.value

    rig.client.behavior = .answer(nil)
    rig.client.alertsBehavior = .answer(.success(WriteFixtures.payload(alerts: [WriteFixtures.alert()])))
    expire.retry()
    _ = await expire.lastSubmit?.value
    #expect(rig.client.recorded.map(\.key) == [key, key])
    // Applied: the sheet closes and the parent shows the server state.
    #expect(model.expiring == nil)
    #expect(model.phases[.expireSilence] == .result(.notSilenced))

    // An empty reason is sent as nil.
    model.openExpire(WriteFixtures.silence("s2"))
    let second = try #require(model.expiring)
    second.confirm()
    _ = await second.lastSubmit?.value
    #expect(rig.client.recorded.count == 3)
  }

  @Test func expireResultTable() throws {
    let alert = WriteFixtures.alert(silencedBy: ["s2"])
    let expire = AlertWrite.expireSilence(id: "s1", reason: nil)
    let at = Date(timeIntervalSince1970: 0)
    let others = AlertSnapshotAfterWrite(alert: alert, silences: [WriteFixtures.silence("s2")], readAt: at)
    #expect(AlertWriteControlsModel.ResultText.make(.expireSilence, expire, others) == .silenceExpired)
    let still = AlertSnapshotAfterWrite(alert: alert, silences: [WriteFixtures.silence("s1")], readAt: at)
    let end = try #require(WireTimestamp("2026-01-01T01:00:00.000Z").date)
    #expect(AlertWriteControlsModel.ResultText.make(.expireSilence, expire, still) == .silencedUntil(end))
    let none = AlertSnapshotAfterWrite(alert: alert, silences: [], readAt: at)
    #expect(AlertWriteControlsModel.ResultText.make(.expireSilence, expire, none) == .notSilenced)
    #expect(AlertWriteControlsModel.ResultText.make(.silence, .removeAck, none) == .notSilenced)
    #expect(AlertWriteControlsModel.ResultText.notSilenced.line(kind: .silence, clock: .utc).tone == .warn)
  }

  // MARK: Results that no longer hold

  @Test func oppositeWriteReplacesTheEarlierResult() async {
    let rig = CoordinatorRig()
    rig.client.behavior = .answer(nil)
    let model = makeModel(rig)
    rig.client.alertsBehavior = .answer(.success(WriteFixtures.payload(alerts: [WriteFixtures.alert(ackBy: "user-0002")])))
    await model.submit(.ack(note: nil), key: .make())
    rig.client.alertsBehavior = .answer(.success(WriteFixtures.payload()))
    await model.submit(.removeAck, key: .make())
    #expect(model.phases[.ack] == nil)
    #expect(model.phases[.removeAck] == .result(.notAcknowledged))

    rig.client.alertsBehavior = .answer(.success(WriteFixtures.payload(
      alerts: [WriteFixtures.alert(silencedBy: ["s1"])], silences: [WriteFixtures.silence("s1")])))
    await model.submit(rig.validSilence, key: .make())
    rig.client.alertsBehavior = .answer(.success(WriteFixtures.payload()))
    await model.submit(.expireSilence(id: "s1", reason: nil), key: .make())
    #expect(model.phases[.silence] == nil)
    #expect(model.phases[.expireSilence] == .result(.notSilenced))
  }

  @Test func resultEndsWhenTheAlertChangesElsewhere() async {
    let rig = CoordinatorRig()
    rig.client.behavior = .answer(nil)
    let acked = WriteFixtures.alert(ackBy: "user-0002")
    rig.client.alertsBehavior = .answer(.success(WriteFixtures.payload(alerts: [acked])))
    let model = makeModel(rig)
    await model.submit(.ack(note: nil), key: .make())
    model.alertChanged(acked)
    #expect(model.phases[.ack] != nil)
    // Silencing it elsewhere says nothing about the acknowledgement.
    model.alertChanged(WriteFixtures.alert(silencedBy: ["s9"], ackBy: "user-0002"))
    #expect(model.phases[.ack] != nil)
    // Someone removed the acknowledgement.
    model.alertChanged(WriteFixtures.alert())
    #expect(model.phases[.ack] == nil)
  }

  @Test func refreshingLineEndsWhenTheAlertShowsTheWrite() async {
    let rig = CoordinatorRig()
    rig.client.behavior = .answer(nil)
    rig.client.alertsBehavior = .answer(.failure(.unreachable(.offline)))
    let model = makeModel(rig)
    await model.submit(.ack(note: nil), key: .make())
    #expect(model.phases[.ack] == .result(.appliedRefreshing))
    model.alertChanged(WriteFixtures.alert())
    #expect(model.phases[.ack] != nil)
    model.alertChanged(WriteFixtures.alert(ackBy: "user-0002"))
    #expect(model.phases[.ack] == nil)
  }

  @Test func alertChangeKeepsAFailure() async {
    let rig = CoordinatorRig()
    rig.client.behavior = .answer(.unreachable(.offline))
    let model = makeModel(rig)
    await model.submit(.ack(note: nil), key: .make())
    model.alertChanged(WriteFixtures.alert(ackBy: "user-0002"))
    guard case .failed? = model.phases[.ack] else {
      Issue.record("the failure line went away")
      return
    }
  }

  // MARK: Two silences

  @Test func secondExpireWaitsForTheFirstAndItsSheetStaysOpen() async throws {
    let rig = CoordinatorRig()
    rig.client.behavior = .after(.seconds(1), rig.clock, nil)
    let model = makeModel(rig)
    model.openExpire(WriteFixtures.silence("s1"))
    let first = try #require(model.expiring)
    model.openExpire(WriteFixtures.silence("s2"))
    let second = try #require(model.expiring)
    first.confirm()
    #expect(await rig.clock.waitPatientlyForSleepers(2))
    #expect(!second.canConfirm)
    second.confirm()
    #expect(second.lastSubmit == nil)
    // No further sheet opens meanwhile.
    model.openExpire(WriteFixtures.silence("s3"))
    #expect(model.expiring === second)
    await rig.clock.advance(by: .seconds(1))
    _ = await first.lastSubmit?.value
    #expect(rig.client.calls == 1)
    // The first write's success does not close the second sheet.
    #expect(model.expiring === second)
    #expect(second.canConfirm)
  }

  @Test func expireConfirmAfterAnUnknownResultRepeatsTheRequest() async throws {
    let rig = CoordinatorRig()
    rig.client.behavior = .answer(.timeout)
    let model = makeModel(rig)
    model.openExpire(WriteFixtures.silence("s1"))
    let sheet = try #require(model.expiring)
    sheet.confirm()
    _ = await sheet.lastSubmit?.value
    sheet.confirm()
    _ = await sheet.lastSubmit?.value
    sheet.reason = "Maintenance finished early"
    sheet.confirm()
    _ = await sheet.lastSubmit?.value
    let keys = rig.client.recorded.map(\.key)
    #expect(keys.count == 3)
    #expect(keys[0] == keys[1])
    #expect(keys[2] != keys[1])
  }
}
