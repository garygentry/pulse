import ConnectionStore
import Foundation
import GlanceCore
import PulseKit
import PulseTestSupport
import Synchronization
import Testing
@testable import Glance

/// A scripted client. Write calls follow `behavior`; `alerts()` follows `alertsBehavior`.
final class ScriptedWriteClient: GlanceWriteClient {
  enum Behavior: Sendable {
    /// Answer at once.
    case answer(PulseError?)
    /// Wait on `clock` for the duration, then answer. Cancellation throws `.cancelled`.
    case after(Duration, TestClock, PulseError?)
    /// Never answer until cancelled (real-time sleep, so it registers no test-clock sleeper).
    case hang
  }
  enum AlertsBehavior: Sendable {
    case answer(Result<AlertsPayload, PulseError>)
    case after(Duration, TestClock, Result<AlertsPayload, PulseError>)
  }
  struct Call: Sendable {
    let kind: AlertWriteKind
    let key: IdempotencyKey
    let timeout: Duration
    let note: String?
    let silence: CreateSilenceBody?
  }
  private struct State {
    var behavior: Behavior = .hang
    var alertsBehavior: AlertsBehavior = .answer(.success(WriteFixtures.payload()))
    var calls: [Call] = []
    var cancelled = 0
    var alertsCalls = 0
    var replaysByKey = false
    var stored: [IdempotencyKey: PulseError?] = [:]
  }
  private let state = Mutex(State())

  var behavior: Behavior {
    get { state.withLock { $0.behavior } }
    set { state.withLock { $0.behavior = newValue } }
  }
  var alertsBehavior: AlertsBehavior {
    get { state.withLock { $0.alertsBehavior } }
    set { state.withLock { $0.alertsBehavior = newValue } }
  }
  /// Keeps each answer under its key and repeats it, as the server does for a finished write.
  var replaysByKey: Bool {
    get { state.withLock { $0.replaysByKey } }
    set { state.withLock { $0.replaysByKey = newValue } }
  }
  /// Write calls received.
  var calls: Int { state.withLock { $0.calls.count } }
  var recorded: [Call] { state.withLock { $0.calls } }
  /// Write requests that saw cancellation.
  var cancelled: Int { state.withLock { $0.cancelled } }
  var alertsCalls: Int { state.withLock { $0.alertsCalls } }

  private func run(_ call: Call) async throws(PulseError) {
    let behavior = state.withLock { s -> Behavior in
      s.calls.append(call)
      guard s.replaysByKey else { return s.behavior }
      if let stored = s.stored[call.key] { return .answer(stored) }
      if case .answer(let error) = s.behavior { s.stored[call.key] = .some(error) }
      return s.behavior
    }
    switch behavior {
    case .answer(let error?): throw error
    case .answer(nil): return
    case .after(let delay, let clock, let error):
      do { try await clock.sleep(until: clock.now.advanced(by: delay)) } catch { throw cancel() }
      if let error { throw error }
    case .hang:
      do { try await Task.sleep(for: .seconds(3600)) } catch { throw cancel() }
      throw .cancelled
    }
  }

  private func cancel() -> PulseError {
    state.withLock { $0.cancelled += 1 }
    return .cancelled
  }

  func acknowledge(fingerprint: String, note: String?, key: IdempotencyKey, credential: DeviceCredential,
                   timeout: Duration) async throws(PulseError) -> SetAckResult {
    try await run(Call(kind: .ack, key: key, timeout: timeout, note: note, silence: nil))
    return SetAckResult(fingerprint: fingerprint, at: "2026-01-01T00:00:00.000Z")
  }
  func removeAcknowledgement(fingerprint: String, key: IdempotencyKey, credential: DeviceCredential,
                             timeout: Duration) async throws(PulseError) -> RemoveAckResult {
    try await run(Call(kind: .removeAck, key: key, timeout: timeout, note: nil, silence: nil))
    return RemoveAckResult(fingerprint: fingerprint, removed: true)
  }
  func createSilence(_ body: CreateSilenceBody, key: IdempotencyKey, credential: DeviceCredential,
                     timeout: Duration) async throws(PulseError) -> CreateSilenceResult {
    try await run(Call(kind: .silence, key: key, timeout: timeout, note: nil, silence: body))
    return CreateSilenceResult(silenceId: "s1", endsAt: body.endsAt)
  }
  func expireSilence(id: String, rationale: String?, key: IdempotencyKey, credential: DeviceCredential,
                     timeout: Duration) async throws(PulseError) -> ExpireSilenceResult {
    try await run(Call(kind: .expireSilence, key: key, timeout: timeout, note: rationale, silence: nil))
    return ExpireSilenceResult(silenceId: id)
  }
  func alerts() async throws(PulseError) -> AlertsPayload {
    let behavior = state.withLock { s -> AlertsBehavior in
      s.alertsCalls += 1
      return s.alertsBehavior
    }
    switch behavior {
    case .answer(let result): return try result.get()
    case .after(let delay, let clock, let result):
      do { try await clock.sleep(until: clock.now.advanced(by: delay)) } catch { throw .cancelled }
      return try result.get()
    }
  }
}

/// Alerts payload builders. Placeholder values only.
enum WriteFixtures {
  static let fingerprint = "0000000000000001"

  static func alert(_ fingerprint: String = fingerprint, silencedBy: [String] = [], ackBy: String? = nil) -> ActiveAlert {
    ActiveAlert(ack: ackBy.map { AlertAck(at: "2026-01-01T00:00:00.000Z", by: $0, note: nil) }, annotations: [:],
                fingerprint: fingerprint, group: nil, historyRef: nil, inhibitedBy: [],
                labels: ["alertname": "ExampleHostDown"], name: "ExampleHostDown", receivers: [],
                severity: "critical", silencedBy: silencedBy, startsAt: "2026-01-01T00:00:00.000Z",
                state: .known(.firing), target: nil)
  }

  static func silence(_ id: String) -> ActiveSilence {
    ActiveSilence(comment: "[pulse] maintenance", createdBy: "user-0001", endsAt: "2026-01-01T01:00:00.000Z",
                  id: id, matchers: [SilenceMatcher(isEqual: true, isRegex: false, name: "alertname",
                                                    value: "ExampleHostDown")],
                  startsAt: "2026-01-01T00:00:00.000Z", state: .known(.active))
  }

  static func payload(alerts: [ActiveAlert] = [alert()], silences: [ActiveSilence] = []) -> AlertsPayload {
    let ok = DataAvailability(lastGoodAt: nil, message: nil, source: .known(.alertmanagerAlerts),
                              state: .known(.current))
    return AlertsPayload(alertmanager: ok, alerts: alerts, generatedAt: "2026-01-01T00:00:00.000Z", rules: [],
                         silences: silences, vmalert: ok)
  }
}

/// The active session's alerts store, scripted.
@MainActor
final class FakeAlertsSession: ActiveAlertsRefreshing {
  let serverID: ServerID
  var alertsValue: (payload: AlertsPayload, requestedAt: Date)?
  var refreshes = 0
  /// Applied by `refreshAlerts()` when set.
  var onRefresh: (payload: AlertsPayload, requestedAt: Date)?
  /// `refreshAlerts()` does not return, even when cancelled, until `release()`.
  var hangs = false
  private var held: [CheckedContinuation<Void, Never>] = []
  var isHanging: Bool { !held.isEmpty }
  func release() {
    let all = held
    held = []
    all.forEach { $0.resume() }
  }
  init(serverID: ServerID) { self.serverID = serverID }
  func refreshAlerts() async {
    refreshes += 1
    if hangs { await withCheckedContinuation { held.append($0) } }
    if let onRefresh { alertsValue = onRefresh }
  }
}

@MainActor
final class FakeCredentials: WriteCredentialSource {
  var pushServer: ServerID?
  var credentialValue: DeviceCredential? = DeviceCredential(validating: String(repeating: "A", count: 43))
  func credential(for server: ServerID) -> DeviceCredential? {
    pushServer == server ? credentialValue : nil
  }
}

@MainActor
final class FakeHints: WriteHintAccess {
  var hints: [ServerID: DeviceWriteHint] = [:]
  var recorded: [(WriteOutcome, ServerID)] = []
  func hint(for server: ServerID) -> DeviceWriteHint? { hints[server] }
  func record(_ outcome: WriteOutcome, on server: ServerID) async -> Bool {
    recorded.append((outcome, server))
    guard let denial = outcome.hintEffect else { return false }
    hints[server] = DeviceWriteHint(ack: false, silence: false, denial: denial, at: Date(timeIntervalSince1970: 0))
    return true
  }
}

final class WallBox: Sendable {
  private let value: Mutex<Date>
  init(_ date: Date) { value = Mutex(date) }
  var now: Date { value.withLock { $0 } }
  func advance(_ seconds: TimeInterval) { value.withLock { $0 = $0.addingTimeInterval(seconds) } }
}

@MainActor
final class CoordinatorRig {
  let push = ServerID.make()
  let other = ServerID.make()
  let unsaved = ServerID.make()
  let clock = TestClock()
  let wall = WallBox(Date(timeIntervalSince1970: 1_800_000_000))
  let client = ScriptedWriteClient()
  var session: FakeAlertsSession?
  let credentials = FakeCredentials()
  let hints = FakeHints()
  var capabilities: [ServerCapability] = [KnownCapability.push, KnownCapability.writes]
  lazy var coordinator: WriteCoordinator = {
    let wall = self.wall
    let deps = WriteCoordinatorDependencies(
      credentials: credentials, hints: hints,
      // Weak, not unowned: a test's unawaited background re-read may run after the rig is gone.
      capabilities: { [weak self] _ in self?.capabilities ?? [] },
      client: { [weak self] id in
        guard let self, id != self.unsaved else { return nil }
        return self.client
      },
      activeAlerts: { [weak self] in self?.session },
      nickname: { _ in "Example" },
      clock: WriteClock(clock),
      wallNow: { wall.now })
    return WriteCoordinator(dependencies: deps)
  }()

  init() {
    credentials.pushServer = push
    hints.hints[push] = DeviceWriteHint(ack: true, silence: true, denial: nil, at: wall.now)
  }

  var target: AlertWriteTarget { AlertWriteTarget(server: push, fingerprint: "0000000000000001", alertName: "ExampleHostDown") }

  var validSilence: AlertWrite {
    .silence(matchers: [SilenceMatcherInput(name: "alertname", value: "ExampleHostDown")],
             endsAt: wall.now.addingTimeInterval(3600), rationale: "Planned maintenance window")
  }

  /// A deadline already spent, so the not-yet-sending path returns at once.
  var spent: WriteDeadline { coordinator.deadline(after: .zero) }
}

@MainActor
struct WriteCoordinatorTests {
  // MARK: Gate

  @Test func secondPerformSameKindIsAlreadyInFlight() async {
    let rig = CoordinatorRig()
    let c = rig.coordinator
    let target = rig.target
    let first = Task { await c.perform(.ack(note: nil), on: target, key: .make(), deadline: c.deadline(), origin: .detail) }
    #expect(await rig.clock.waitPatientlyForSleepers(1))
    #expect(c.isInFlight(target, kind: .ack))
    let second = await c.perform(.ack(note: nil), on: target, key: .make(), deadline: c.deadline(), origin: .detail)
    #expect(second == .alreadyInFlight)
    #expect(c.isInFlight(target, kind: .ack))
    await rig.clock.advance(by: .seconds(5))
    #expect(await first.value == .timedOut)
    #expect(!c.isInFlight(target, kind: .ack))
    #expect(rig.client.calls == 1)
  }

  @Test func differentKindProceeds() async {
    let rig = CoordinatorRig()
    let c = rig.coordinator
    let target = rig.target
    let ack = Task { await c.perform(.ack(note: nil), on: target, key: .make(), deadline: c.deadline(), origin: .detail) }
    #expect(await rig.clock.waitPatientlyForSleepers(1))
    let remove = Task { await c.perform(.removeAck, on: target, key: .make(), deadline: c.deadline(), origin: .detail) }
    #expect(await rig.clock.waitPatientlyForSleepers(2))
    #expect(c.inFlight.count == 2)
    await rig.clock.advance(by: .seconds(5))
    #expect(await ack.value == .timedOut)
    #expect(await remove.value == .timedOut)
    #expect(c.inFlight.isEmpty)
    #expect(rig.client.calls == 2)
  }

  @Test func slotClearsOnEveryEarlyReturn() async {
    // Each case ends at a different early return; every one must free the slot.
    let cases: [(String, @MainActor (CoordinatorRig) -> AlertWriteTarget)] = [
      ("pushOff", { $0.credentials.pushServer = nil; return $0.target }),
      ("notPushServer", { AlertWriteTarget(server: $0.other, fingerprint: "0000000000000001", alertName: nil) }),
      ("unsaved", { $0.credentials.pushServer = $0.unsaved; return AlertWriteTarget(server: $0.unsaved, fingerprint: "0000000000000001", alertName: nil) }),
      ("unavailable", { $0.hints.hints[$0.push] = DeviceWriteHint(ack: false, silence: false, denial: .unsupported, at: $0.wall.now); return $0.target }),
      ("invalid", { AlertWriteTarget(server: $0.push, fingerprint: "", alertName: nil) }),
      ("noDevice", { $0.credentials.credentialValue = nil; return $0.target }),
      ("spentDeadline", { $0.target }),
    ]
    for (name, setup) in cases {
      let rig = CoordinatorRig()
      let target = setup(rig)
      for _ in 0..<2 {
        let outcome = await rig.coordinator.perform(.ack(note: nil), on: target, key: .make(), deadline: rig.spent,
                                                    origin: .detail)
        #expect(outcome != .alreadyInFlight, "\(name)")
      }
      #expect(rig.coordinator.inFlight.isEmpty, "\(name)")
      #expect(rig.client.calls == 0, "\(name)")
    }
  }

  // MARK: Pre-send checks

  @Test func pushOffIsNotPermittedPushOff() async {
    let rig = CoordinatorRig()
    rig.credentials.pushServer = nil
    let o = await rig.coordinator.perform(.ack(note: nil), on: rig.target, key: .make(), deadline: rig.spent, origin: .detail)
    #expect(o == .notPermitted(.pushOff))
    #expect(rig.client.calls == 0)
  }

  @Test func otherServerIsNotPushServer() async {
    let rig = CoordinatorRig()
    let target = AlertWriteTarget(server: rig.other, fingerprint: "0000000000000001", alertName: nil)
    let o = await rig.coordinator.perform(.ack(note: nil), on: target, key: .make(), deadline: rig.spent, origin: .detail)
    #expect(o == .notPermitted(.notPushServer))
    #expect(rig.client.calls == 0)
  }

  @Test func unsavedServerIsNotPushServer() async {
    let rig = CoordinatorRig()
    rig.credentials.pushServer = rig.unsaved
    let target = AlertWriteTarget(server: rig.unsaved, fingerprint: "0000000000000001", alertName: nil)
    let o = await rig.coordinator.perform(.ack(note: nil), on: target, key: .make(), deadline: rig.spent, origin: .detail)
    #expect(o == .notPermitted(.notPushServer))
    #expect(rig.client.calls == 0)
  }

  @Test func unavailableHintSendsNothing() async {
    let rig = CoordinatorRig()
    let denial = WriteDenial.server(.known(.capabilityFalse))
    rig.hints.hints[rig.push] = DeviceWriteHint(ack: false, silence: true, denial: denial, at: rig.wall.now)
    let key = IdempotencyKey.make()
    let ack = await rig.coordinator.perform(.ack(note: nil), on: rig.target, key: key, deadline: rig.spent, origin: .detail)
    #expect(ack == .notPermitted(.unavailable(denial)))
    #expect(rig.coordinator.attemptedWrite(for: key) == nil)
    // Silence is still offered: it gets past the gate.
    let silence = await rig.coordinator.perform(rig.validSilence, on: rig.target, key: .make(), deadline: rig.spent,
                                                origin: .detail)
    #expect(silence == .timedOut)
    // Capabilities without `writes` → unsupported.
    rig.capabilities = [KnownCapability.push]
    let none = await rig.coordinator.perform(rig.validSilence, on: rig.target, key: .make(), deadline: rig.spent,
                                             origin: .detail)
    #expect(none == .notPermitted(.unavailable(.unsupported)))
    #expect(rig.client.calls == 0)
    #expect(rig.hints.recorded.map(\.0) == [ack, silence, none])
  }

  @Test func invalidSilenceIsInvalidRuleAndSendsNothing() async {
    let rig = CoordinatorRig()
    let key = IdempotencyKey.make()
    let write = AlertWrite.silence(matchers: [SilenceMatcherInput(name: "alertname", value: "ExampleHostDown")],
                                   endsAt: rig.wall.now.addingTimeInterval(3600), rationale: "short")
    let o = await rig.coordinator.perform(write, on: rig.target, key: key, deadline: rig.spent, origin: .detail)
    #expect(o == .invalid(.rationaleTooShort))
    #expect(rig.coordinator.attemptedWrite(for: key) == nil)
    #expect(rig.client.calls == 0)
  }

  @Test func noCredentialIsNoDevice() async {
    let rig = CoordinatorRig()
    rig.credentials.credentialValue = nil
    let key = IdempotencyKey.make()
    let o = await rig.coordinator.perform(.removeAck, on: rig.target, key: key, deadline: rig.spent, origin: .detail)
    #expect(o == .notPermitted(.noDevice))
    #expect(rig.coordinator.attemptedWrite(for: key) == nil)
    #expect(rig.client.calls == 0)
  }

  // MARK: Memory and retries

  @Test func attemptedWriteReturnsExactBodyBoundedAt32() async {
    let rig = CoordinatorRig()
    let silence = rig.validSilence
    let first = IdempotencyKey.make()
    _ = await rig.coordinator.perform(silence, on: rig.target, key: first, deadline: rig.spent, origin: .detail)
    #expect(rig.coordinator.attemptedWrite(for: first) == silence)
    var keys: [IdempotencyKey] = []
    for i in 0..<32 {
      let key = IdempotencyKey.make()
      keys.append(key)
      _ = await rig.coordinator.perform(.ack(note: "note \(i)"), on: rig.target, key: key, deadline: rig.spent,
                                        origin: .detail)
    }
    #expect(rig.coordinator.attemptedWrite(for: first) == nil)
    for (i, key) in keys.enumerated() {
      #expect(rig.coordinator.attemptedWrite(for: key) == .ack(note: "note \(i)"))
    }
    #expect(rig.coordinator.attemptedWrite(for: .make()) == nil)
    #expect(rig.client.calls == 0)
  }

  @Test func pendingRetryExpiresAfter24h() {
    let rig = CoordinatorRig()
    let c = rig.coordinator
    let retry = PendingRetry(key: .make(), action: .ack, at: rig.wall.now)
    c.setPendingRetry(retry, server: rig.push, fingerprint: "0000000000000001")
    rig.wall.advance(24 * 3600 - 1)
    #expect(c.pendingRetry(server: rig.push, fingerprint: "0000000000000001") == retry)
    rig.wall.advance(1)
    #expect(c.pendingRetry(server: rig.push, fingerprint: "0000000000000001") == nil)
    // Removed on the next mutation.
    c.clearPendingRetry(server: rig.push, fingerprint: "0000000000000002")
    #expect(c.pendingRetries.isEmpty)
    #expect(rig.client.calls == 0)
  }

  @Test func latestPendingRetryWinsPerAlert() {
    let rig = CoordinatorRig()
    let c = rig.coordinator
    let older = PendingRetry(key: .make(), action: .ack, at: rig.wall.now)
    let newer = PendingRetry(key: .make(), action: .silence, at: rig.wall.now.addingTimeInterval(5))
    let elsewhere = PendingRetry(key: .make(), action: .removeAck, at: rig.wall.now)
    c.setPendingRetry(older, server: rig.push, fingerprint: "0000000000000001")
    c.setPendingRetry(newer, server: rig.push, fingerprint: "0000000000000001")
    c.setPendingRetry(elsewhere, server: rig.push, fingerprint: "0000000000000002")
    #expect(c.pendingRetry(server: rig.push, fingerprint: "0000000000000001") == newer)
    #expect(c.pendingRetry(server: rig.push, fingerprint: "0000000000000002") == elsewhere)
    c.clearPendingRetry(server: rig.push, fingerprint: "0000000000000001")
    #expect(c.pendingRetry(server: rig.push, fingerprint: "0000000000000001") == nil)
    #expect(c.pendingRetry(server: rig.push, fingerprint: "0000000000000002") == elsewhere)
  }

  // MARK: Target and availability

  @Test func alertWriteTargetAlertNameNilWhenLabelAbsentOrEmpty() {
    let server = ServerID.make()
    func alert(_ labels: [String: String]) -> ActiveAlert {
      ActiveAlert(ack: nil, annotations: [:], fingerprint: "0000000000000001", group: nil, historyRef: nil,
                  inhibitedBy: [], labels: labels, name: "ExampleHostDown", receivers: [], severity: "critical",
                  silencedBy: [], startsAt: "2026-01-01T00:00:00.000Z", state: .known(.firing), target: nil)
    }
    #expect(AlertWriteTarget(alert: alert([:]), server: server).alertName == nil)
    #expect(AlertWriteTarget(alert: alert(["alertname": ""]), server: server).alertName == nil)
    let named = AlertWriteTarget(alert: alert(["alertname": "ExampleHostDown", "host": "a.example.com"]), server: server)
    #expect(named.alertName == "ExampleHostDown")
    #expect(named.fingerprint == "0000000000000001")
    #expect(named.server == server)
  }

  @Test func availabilityUsesPushServerCapabilitiesAndHint() {
    let rig = CoordinatorRig()
    let c = rig.coordinator
    #expect(c.availability(for: rig.target) == WriteAvailability(ack: true, silence: true, reason: nil))
    // Not the push server.
    let other = AlertWriteTarget(server: rig.other, fingerprint: "0000000000000001", alertName: nil)
    #expect(c.availability(for: other) == WriteAvailability(ack: false, silence: false, reason: .notPushServer))
    // Partial hint passes the denial through.
    rig.hints.hints[rig.push] = DeviceWriteHint(ack: true, silence: false, denial: .crossOrigin, at: rig.wall.now)
    #expect(c.availability(for: rig.target) == WriteAvailability(ack: true, silence: false, reason: .crossOrigin))
    // No hint → none.
    rig.hints.hints[rig.push] = nil
    #expect(c.availability(for: rig.target) == .none)
    // No `writes` capability → none, even with a full hint.
    rig.hints.hints[rig.push] = DeviceWriteHint(ack: true, silence: true, denial: nil, at: rig.wall.now)
    rig.capabilities = [KnownCapability.push]
    #expect(c.availability(for: rig.target) == .none)
    // Push off → not the push server.
    rig.capabilities = [KnownCapability.writes]
    rig.credentials.pushServer = nil
    #expect(c.availability(for: rig.target).reason == .notPushServer)
    #expect(rig.client.calls == 0)
  }
}
