import ConnectionStore
import Foundation
import NotificationsCore
import PulseKit
import PulseMock
import Testing
@testable import Notifications
@testable import Onboarding

// MARK: - Harness

/// A pairing flow over the real `PushController` that `NotificationsModule.install` built, against PulseMock on
/// loopback. The flow is built beside the coordinator's own (same store, lane, center, registrar and device info) so
/// its Debug `logSink` can be set; the coordinator's flow is left unused. The coordinator is started, so the lane is
/// ready before any token arrives.
@MainActor
final class PairingOutcomeHarness {
  /// The only token literal in these tests (22 `A`s, the pairing-token pattern).
  static let token = "AAAAAAAAAAAAAAAAAAAAAA"

  let h: CoordinatorHarness
  private(set) var lines: [String] = []
  private(set) var flow: PairingFlow!

  var mock: MockServer { h.base.mock }
  /// `pulse-b`'s mock, when started with `withServerB`.
  var mockB: MockServer { h.base.extraMocks[0] }
  /// `pulse-a`, the main mock's server.
  var serverA: ServerID { h.serverID }
  var serverB: ServerID { h.base.server(named: "pulse-b").id }
  var controller: PushController { h.controller }

  /// Starts the mocks (push capability on), seeds the placeholder pairing for `pulse-a` when `pushOnA` (with
  /// `preferences` both chosen and confirmed, when given), installs and starts the coordinator, then builds the flow.
  static func start(redeemScenario: String? = nil, registrar: StubRemoteRegistrar? = nil, withServerB: Bool = false,
                    pushOnA: Bool = false,
                    preferences: NotificationPreferences? = nil) async throws -> PairingOutcomeHarness {
    var scenarios: [MockOperation: String] = [:]
    if let redeemScenario { scenarios[.pairingRedeem] = redeemScenario }
    let h = try await CoordinatorHarness.start(
      scenarios: scenarios, registrar: registrar, extraServers: withServerB ? ["pulse-b"] : [],
      seed: { base in
        guard pushOnA else { return }
        var record = try PairingFixtures.seedPairing(store: base.store, server: base.serverID)
        if let preferences {
          record.preferences = preferences
          record.confirmedPreferences = preferences
          try base.pairingStore.update(record, for: base.serverID)
        }
      })
    await h.coordinator.start()
    let harness = PairingOutcomeHarness(h: h)
    if pushOnA { #expect(harness.controller.pushServer == h.serverID) }
    return harness
  }

  private init(h: CoordinatorHarness) {
    self.h = h
    let platform = h.coordinator.platform
    var dependencies = PairingDependencies(
      store: h.store, lane: h.controller, center: platform.center, registrar: platform.registrar,
      deviceInfo: platform.deviceInfo, clock: ContinuousClock(), otherModalPresented: { false })
    dependencies.logSink = { [weak self] line in self?.lines.append(line) }
    flow = PairingFlow(dependencies: dependencies)
  }

  func receive(_ server: ServerID) {
    flow.receive(server: server, secret: SecretParameter(Self.token))
  }

  var confirmation: PairingConfirmationModel? {
    if case .confirmation(let m)? = flow.presentation?.content { m } else { nil }
  }
  var result: PairingResultModel? {
    if case .result(let m)? = flow.presentation?.content { m } else { nil }
  }

  func awaitConfirmation() async -> PairingConfirmationModel? {
    _ = await mainWithin(seconds: 10) { confirmation != nil }
    return confirmation
  }

  func awaitResult(seconds: Double = 15) async -> PairingResultModel? {
    _ = await mainWithin(seconds: seconds) { result != nil }
    return result
  }

  /// Receives a token for `server`, confirms through `PairingSheetActions` (with `name`, or the suggested name) and
  /// waits for the result.
  func runToResult(_ server: ServerID, name: String? = nil, seconds: Double = 15) async -> PairingResultModel? {
    receive(server)
    guard let confirmation = await awaitConfirmation() else { return nil }
    let actions: any PairingSheetActions = flow
    actions.confirm(displayName: name ?? confirmation.displayName)
    return await awaitResult(seconds: seconds)
  }

  /// The mock's requests for `operation`.
  func requests(_ operation: ContractOperation, on server: MockServer? = nil) -> [MockRequestRecord] {
    (server ?? mock).requests.filter { $0.operation == operation }
  }

  /// No rendered log line carries the token, and the run's token box is spent or discarded.
  func expectTokenNeverLogged(sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(!lines.isEmpty, sourceLocation: sourceLocation)
    #expect(!lines.contains { $0.contains(Self.token) }, sourceLocation: sourceLocation)
    #expect(flow.debugLastToken?.isLive == false, sourceLocation: sourceLocation)
  }

  var outcomeLines: [String] { lines.filter { $0.hasPrefix("push.pair.outcome") } }

  func stop() async { await h.stop() }
}

/// One row of `eachRedeemOutcome`.
struct RedeemOutcomeRow: Sendable, CustomTestStringConvertible {
  /// The `pairing-redeem` scenario, or `nil` for the mock's unreachable switch.
  let scenario: String?
  let outcome: RedeemOutcome
  let registration: RegistrationOutcome?

  var end: PairingFlowEnd { .redeem(outcome, registration: registration) }
  var testDescription: String { scenario ?? "unreachable" }
}

// MARK: - Tests

@MainActor
@Suite("PairingFlow outcomes (real lane)", .serialized, .timeLimit(.minutes(1)))
struct PairingFlowOutcomeTests {
  typealias H = PairingOutcomeHarness

  nonisolated static let rows: [RedeemOutcomeRow] = [
    RedeemOutcomeRow(scenario: "redeemed", outcome: .redeemed, registration: .ok),
    RedeemOutcomeRow(scenario: "pairing-refused", outcome: .tokenRefused, registration: nil),
    RedeemOutcomeRow(scenario: "device-cap-reached", outcome: .capReached, registration: nil),
    RedeemOutcomeRow(scenario: "rate-limited", outcome: .rateLimited, registration: nil),
    RedeemOutcomeRow(scenario: "push-unavailable", outcome: .pushUnavailable, registration: nil),
    RedeemOutcomeRow(scenario: "push-not-configured", outcome: .notSetUp, registration: nil),
    RedeemOutcomeRow(scenario: "server-error", outcome: .serverError, registration: nil),
    RedeemOutcomeRow(scenario: "timeout", outcome: .timedOut, registration: nil),
    RedeemOutcomeRow(scenario: nil, outcome: .unreachable, registration: nil),
  ]

  @Test("The outcome table covers all nine outcomes")
  func rowsComplete() {
    #expect(Self.rows.count == 9)
    #expect(Set(Self.rows.map(\.outcome.logLabel)).count == 9)
  }

  @Test("Each redeem outcome ends the flow with its result", arguments: rows)
  func eachRedeemOutcome(_ row: RedeemOutcomeRow) async throws {
    let h = try await H.start(redeemScenario: row.scenario)
    defer { Task { await h.stop() } }
    if row.outcome == .redeemed {
      try await h.mock.select(scenario: "registered", for: .deviceRegister)
    }
    if row.scenario == nil { try await h.mock.apply(.unreachable) }

    let result = try #require(await h.runToResult(h.serverA, seconds: row.outcome == .timedOut ? 20 : 10))
    #expect(result.end == row.end)
    #expect(result.sheetResult.kind == .redeem(row.outcome, registration: row.registration))
    #expect(result.sheetResult.serverName == "pulse-a")
    #expect(h.outcomeLines.count == 1)
    #expect(h.outcomeLines.first?.hasSuffix("mode=fresh outcome=\(row.outcome.logLabel)") == true)
    // One attempt, no retry. With the unreachable switch the listener is down, so nothing can be recorded.
    #expect(h.requests(.pairingRedeem).count == (row.scenario == nil ? 0 : 1))
    if row.outcome == .redeemed {
      #expect(h.requests(.deviceRegister).count == 1)
      #expect(h.controller.pushServer == h.serverA)
    } else {
      #expect(h.controller.pushServer == nil)
    }
    h.expectTokenNeverLogged()
  }

  @Test("A timed-out result names the confirmed display name")
  func timedOutNamesDisplayName() async throws {
    let h = try await H.start(redeemScenario: "timeout")
    defer { Task { await h.stop() } }
    let result = try #require(await h.runToResult(h.serverA, name: "  Lab phone  ", seconds: 20))
    #expect(result.end == .redeem(.timedOut, registration: nil))
    #expect(result.sheetResult.displayName == "Lab phone")
    #expect(h.requests(.pairingRedeem).count == 1)
    h.expectTokenNeverLogged()
  }

  @Test("A failed Keychain write ends storageFailed and gives the credential back")
  func storageFailedResult() async throws {
    let h = try await H.start()
    defer { Task { await h.stop() } }
    h.h.base.secure.failWrites(endingWith: "push/credential")
    let result = try #require(await h.runToResult(h.serverA))
    #expect(result.end == .redeem(.storageFailed, registration: nil))
    #expect(result.sheetResult.kind == .redeem(.storageFailed, registration: nil))
    #expect(h.requests(.pairingRedeem).count == 1)
    let deletes = h.requests(.deviceRemove)
    #expect(deletes.count == 1)
    #expect(deletes.first?.authorization.matchesIssuedCredential == true)
    #expect(h.requests(.deviceRegister).isEmpty)
    #expect(h.controller.pushServer == nil)
    h.expectTokenNeverLogged()
  }

  @Test("Redeemed without an APNs token reports the failed first registration")
  func redeemedButRegistrationFailed() async throws {
    let h = try await H.start(registrar: StubRemoteRegistrar(token: nil))
    defer { Task { await h.stop() } }
    let result = try #require(await h.runToResult(h.serverA))
    let expected = PairingFlowEnd.redeem(.redeemed, registration: .transient(.apnsUnavailable))
    #expect(result.end == expected)
    #expect(result.sheetResult.kind == .redeem(.redeemed, registration: .transient(.apnsUnavailable)))
    #expect(result.sheetResult.isRedeemedNotRegistered)
    #expect(h.requests(.pairingRedeem).count == 1)
    #expect(h.requests(.deviceRegister).isEmpty)
    h.expectTokenNeverLogged()
  }

  @Test("A token for the push server re-pairs: DELETE, then redeem")
  func repairFlow() async throws {
    let h = try await H.start(pushOnA: true)
    defer { Task { await h.stop() } }
    h.receive(h.serverA)
    let confirmation = try #require(await h.awaitConfirmation())
    #expect(confirmation.kind == .repair)
    #expect(confirmation.sheetConfirmation.kind == .repair(server: "pulse-a"))
    h.flow.confirm(displayName: confirmation.displayName)
    let result = try #require(await h.awaitResult())
    #expect(result.end == .redeem(.redeemed, registration: .ok))
    #expect(h.outcomeLines == h.outcomeLines.filter { $0.contains("mode=repair") })
    #expect(h.outcomeLines.count == 1)
    let order = h.mock.requests.compactMap(\.operation).filter { $0 == .deviceRemove || $0 == .pairingRedeem }
    #expect(order == [.deviceRemove, .pairingRedeem])
    #expect(h.requests(.deviceRemove).first?.status == 204)
    #expect(h.controller.pushServer == h.serverA)
    h.expectTokenNeverLogged()
  }

  @Test("Re-pairing the push server starts the new pairing at the default preferences")
  func repairResetsPreferences() async throws {
    let custom = NotificationPreferences(critical: true, warning: true, info: false)
    let h = try await H.start(pushOnA: true, preferences: custom)
    defer { Task { await h.stop() } }
    #expect(h.controller.record?.preferences == custom)
    let result = try #require(await h.runToResult(h.serverA))
    #expect(result.end == .redeem(.redeemed, registration: .ok))
    let record = try #require(try h.h.pairingStore.record(for: h.serverA))
    #expect(record.preferences == .defaults)
    #expect(record.confirmedPreferences == .defaults)
  }

  @Test("Moving push to another server starts the new pairing at the default preferences")
  func moveResetsPreferences() async throws {
    let custom = NotificationPreferences(critical: true, warning: false, info: false)
    let h = try await H.start(withServerB: true, pushOnA: true, preferences: custom)
    defer { Task { await h.stop() } }
    let result = try #require(await h.runToResult(h.serverB))
    #expect(result.end == .redeem(.redeemed, registration: .ok))
    #expect(h.controller.pushServer == h.serverB)
    let record = try #require(try h.h.pairingStore.record(for: h.serverB))
    #expect(record.preferences == .defaults)
    #expect(record.confirmedPreferences == .defaults)
  }

  @Test("A token for another server moves push there, with no warning when the old server answers")
  func moveReachable() async throws {
    let h = try await H.start(withServerB: true, pushOnA: true)
    defer { Task { await h.stop() } }
    h.receive(h.serverB)
    let confirmation = try #require(await h.awaitConfirmation())
    #expect(confirmation.kind == .move(fromName: "pulse-a"))
    #expect(confirmation.sheetConfirmation.kind == .move(from: "pulse-a", to: "pulse-b"))
    h.flow.confirm(displayName: confirmation.displayName)
    let result = try #require(await h.awaitResult())
    #expect(result.end == .redeem(.redeemed, registration: .ok))
    #expect(result.sheetResult.serverName == "pulse-b")
    #expect(result.sheetResult.oldServerWarning == nil)
    #expect(result.sheetResult.releasedServerName == nil)
    #expect(h.outcomeLines.first?.contains("mode=move") == true)
    let delete = try #require(h.requests(.deviceRemove).first)
    let redeem = try #require(h.requests(.pairingRedeem, on: h.mockB).first)
    #expect(h.requests(.deviceRemove).count == 1)
    #expect(h.requests(.pairingRedeem, on: h.mockB).count == 1)
    #expect(h.requests(.pairingRedeem).isEmpty)
    #expect(delete.receivedAt <= redeem.receivedAt)
    #expect(h.controller.pushServer == h.serverB)
    #expect(h.controller.pushDefaultsStore.value.pendingWarnings.isEmpty)
    #expect(!h.h.notices.notices.contains { $0.id.hasPrefix("notifications.warning.") })
    h.expectTokenNeverLogged()
  }

  @Test("A move whose old server is unreachable succeeds with the old-server warning and its notice")
  func moveAUnreachable() async throws {
    let h = try await H.start(withServerB: true, pushOnA: true)
    defer { Task { await h.stop() } }
    try await h.mock.apply(.unreachable)
    let result = try #require(await h.runToResult(h.serverB))
    #expect(result.end == .redeem(.redeemed, registration: .ok))
    #expect(result.sheetResult.oldServerWarning == "pulse-a")
    #expect(result.sheetResult.releasedServerName == nil)
    #expect(h.requests(.pairingRedeem, on: h.mockB).count == 1)
    #expect(h.controller.pushServer == h.serverB)
    let coordinatorDefaults = h.controller.pushDefaultsStore.value
    #expect(coordinatorDefaults.pendingWarnings.map(\.kind) == [.oldServerMaySend(nickname: "pulse-a")])
    let warning = try #require(coordinatorDefaults.pendingWarnings.first)
    #expect(h.h.notices.notices.contains { $0.id == NotificationNotices.warningID(warning.id) })
    h.expectTokenNeverLogged()
  }

  @Test("A move that the new server refuses leaves push off and names the released server")
  func moveRedeemFailsPushOff() async throws {
    let h = try await H.start(withServerB: true, pushOnA: true)
    defer { Task { await h.stop() } }
    try await h.mockB.select(scenario: "pairing-refused", for: .pairingRedeem)
    let result = try #require(await h.runToResult(h.serverB))
    #expect(result.end == .redeem(.tokenRefused, registration: nil))
    #expect(result.pushNowOff == true)
    #expect(result.sheetResult.releasedServerName == "pulse-a")
    #expect(result.sheetResult.oldServerWarning == nil)
    #expect(h.requests(.deviceRemove).count == 1)
    #expect(h.requests(.pairingRedeem, on: h.mockB).count == 1)
    #expect(h.controller.pushServer == nil)
    h.expectTokenNeverLogged()
  }

  @Test("A server removed while its redeem job is queued ends serverRemoved without a request")
  func serverRemovedMidFlow() async throws {
    let h = try await H.start()
    defer { Task { await h.stop() } }
    // `serverA` indexes the saved list, so read it before the removal.
    let a = h.serverA
    // Hold the lane so the redeem job queues behind this one.
    let gate = ModalToggle()
    gate.on = true
    h.controller.lane.enqueue { await PairingFlow.awaitCondition { !gate.on } }

    h.receive(a)
    let confirmation = try #require(await h.awaitConfirmation())
    h.flow.confirm(displayName: confirmation.displayName)
    #expect(await mainWithin(seconds: 5) {
      h.flow.currentStep == .redeeming(.fresh) && h.controller.lane.depth >= 2
    })

    await h.h.store.remove(a)
    #expect(h.h.store.server(a) == nil)
    gate.on = false

    let result = try #require(await h.awaitResult())
    #expect(result.end == .serverRemoved)
    #expect(result.sheetResult.kind == .serverRemoved)
    #expect(result.sheetResult.serverName == "pulse-a")
    #expect(h.requests(.pairingRedeem).isEmpty)
    #expect(h.controller.pushServer == nil)
    h.expectTokenNeverLogged()
  }

  @Test("The token never reaches a log line on the real-lane paths")
  func tokenNeverLogged() async throws {
    // A fresh redeem, a refusal and a move, each through the real controller.
    let fresh = try await H.start()
    defer { Task { await fresh.stop() } }
    #expect(await fresh.runToResult(fresh.serverA) != nil)
    fresh.expectTokenNeverLogged()
    #expect(fresh.lines.contains { $0.hasPrefix("push.pair.claimed") })
    #expect(fresh.lines.contains { $0.hasPrefix("push.permission") })

    let refused = try await H.start(redeemScenario: "pairing-refused")
    defer { Task { await refused.stop() } }
    #expect(await refused.runToResult(refused.serverA)?.end == .redeem(.tokenRefused, registration: nil))
    refused.expectTokenNeverLogged()

    let move = try await H.start(withServerB: true, pushOnA: true)
    defer { Task { await move.stop() } }
    #expect(await move.runToResult(move.serverB)?.end == .redeem(.redeemed, registration: .ok))
    move.expectTokenNeverLogged()
  }
}
