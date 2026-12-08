import Foundation
import NotificationsCore
import Observation
import PulseKit
import PulseTestSupport
import Synchronization
import Testing
@testable import ConnectionStore
@testable import Notifications
@testable import Onboarding
@preconcurrency import UserNotifications

// MARK: - Fakes

/// Stands in for the onboarding/add-flow modals.
@MainActor @Observable
final class ModalToggle {
  var on = false
}

/// A notification center with a scripted answer to the prompt and recorded request options.
final class RecordingCenter: NotificationCenterClient {
  enum Answer: Sendable { case grant, refuse, fail }
  struct Failure: Error {}

  private struct State {
    var permission: PermissionSnapshot
    var answer: Answer
    var options: [UInt] = []
  }

  private let state: Mutex<State>
  private let onRequest: (@Sendable () async -> Void)?

  init(permission: PermissionSnapshot, answer: Answer = .grant, onRequest: (@Sendable () async -> Void)? = nil) {
    state = Mutex(State(permission: permission, answer: answer))
    self.onRequest = onRequest
  }

  var requestedOptions: [UNAuthorizationOptions] {
    state.withLock { $0.options.map(UNAuthorizationOptions.init(rawValue:)) }
  }

  func requestAuthorization(_ options: UNAuthorizationOptions) async throws -> Bool {
    let raw = options.rawValue
    let answer = state.withLock { s -> Answer in
      s.options.append(raw)
      return s.answer
    }
    if let onRequest { await onRequest() }
    switch answer {
    case .grant:
      state.withLock { $0.permission = .grantedForStub }
      return true
    case .refuse: return false
    case .fail: throw Failure()
    }
  }

  func notificationSettings() async -> PermissionSnapshot { state.withLock { $0.permission } }
  func setCategories(_ categories: Set<UNNotificationCategory>) {}
  func removeAllDelivered() {}
  func setBadgeCount(_ count: Int) async throws {}
  func add(_ request: UNNotificationRequest) async throws {}
}

/// Scripted results, recorded jobs and an enqueue gate. Takes the token as the controller does: after the mode
/// check, never for a job it drops.
@MainActor @Observable
final class FakeLane: PairingLane {
  var pushServer: ServerID?
  var started = true
  /// While `true`, `enqueue` holds before taking the token.
  var holding = false
  /// When `true`, `enqueue` takes the token before holding, so the run is committed while held.
  @ObservationIgnored var takeBeforeHold = false
  @ObservationIgnored var script: [PushOperationResult] = []
  @ObservationIgnored var jobs: [PairingRedeemJob] = []
  @ObservationIgnored var onEnqueue: (@MainActor (PairingRedeemJob) -> Void)?

  static let redeemedOK = PushOperationResult.redeem(
    RedeemReport(outcome: .redeemed, registration: .ok, oldReleased: false, oldServerMaySend: nil))

  func waitUntilStarted() async {
    await PairingFlow.awaitCondition { [unowned self] in self.started }
  }

  func enqueue(_ op: PushOperation) async -> PushOperationResult {
    guard case .redeem(let job) = op else { return .completed }
    jobs.append(job)
    onEnqueue?(job)
    if takeBeforeHold {
      guard job.token.take() != nil else { return .dropped(.tokenWithdrawn) }
      await PairingFlow.awaitCondition { [unowned self] in !self.holding }
      return script.isEmpty ? Self.redeemedOK : script.removeFirst()
    }
    await PairingFlow.awaitCondition { [unowned self] in !self.holding }
    let next = script.isEmpty ? Self.redeemedOK : script.removeFirst()
    switch next {
    case .dropped(.pushServerChanged), .dropped(.serverRemoved): return next
    default: break
    }
    guard job.token.take() != nil else { return .dropped(.tokenWithdrawn) }
    return next
  }
}

// MARK: - Harness

@MainActor
final class PairingHarness {
  static let token = "AAAAAAAAAAAAAAAAAAAAAA"
  static let a = ServerID("A0000000-0000-4000-8000-000000000001")!
  static let b = ServerID("B0000000-0000-4000-8000-000000000002")!
  /// Handshaken compatibly, without `push`.
  static let c = ServerID("C0000000-0000-4000-8000-000000000003")!

  let clock = TestClock()
  let store: ConnectionStore
  let lane = FakeLane()
  let center: RecordingCenter
  let registrar = StubRemoteRegistrar(token: nil)
  let modal = ModalToggle()
  private(set) var lines: [String] = []
  private(set) var flow: PairingFlow!

  init(center: RecordingCenter = RecordingCenter(permission: .grantedForStub), model: String = "iPhone") async {
    let at = Date(timeIntervalSince1970: 1_795_132_800)
    func saved(_ id: ServerID, _ name: String, push: Bool) -> SavedServer {
      SavedServer(id: id, baseURL: URL(string: "https://\(name).example.com")!, nickname: name,
                  lastHandshake: HandshakeRecord(outcome: .known(.compatible), contract: nil,
                                                 capabilities: push ? [KnownCapability.push] : [], at: at))
    }
    let servers = [saved(Self.a, "pulse-a", push: true), saved(Self.b, "pulse-b", push: true),
                   saved(Self.c, "pulse-c", push: false)]
    let record = ServerListRecord(formatVersion: ServerListRecord.currentFormatVersion, servers: servers,
                                  activeID: nil, recency: servers.map(\.id))
    let secure = InMemorySecureStore(items: [ServerListRecord.account: (try? record.encoded()) ?? Data()])
    store = ConnectionStore(dependencies: .inMemory(store: secure, clock: ContinuousClock(), transport: .httpsOnly))
    await store.start()
    self.center = center
    var info = StubDeviceInfo()
    info.model = model
    var dependencies = PairingDependencies(
      store: store, lane: lane, center: center, registrar: registrar, deviceInfo: info, clock: clock,
      otherModalPresented: { [modal] in modal.on })
    dependencies.logSink = { [weak self] line in self?.lines.append(line) }
    flow = PairingFlow(dependencies: dependencies)
  }

  func receive(_ server: ServerID, _ value: String = PairingHarness.token) {
    flow.receive(server: server, secret: SecretParameter(value))
  }

  /// Yields and advances the test clock in 100 ms steps until `condition` holds or `budget` has elapsed.
  @discardableResult
  func drive(budget: Duration = .seconds(5), until condition: () -> Bool = { false }) async -> Bool {
    var elapsed = Duration.zero
    while true {
      for _ in 0..<50 {
        if condition() { return true }
        await Task.yield()
      }
      if elapsed >= budget { return condition() }
      await clock.advance(by: .milliseconds(100))
      elapsed += .milliseconds(100)
    }
  }

  var confirmation: PairingConfirmationModel? {
    if case .confirmation(let m)? = flow.presentation?.content { m } else { nil }
  }
  var result: PairingResultModel? {
    if case .result(let m)? = flow.presentation?.content { m } else { nil }
  }
  var guidance: PermissionGuidanceModel? {
    if case .permissionGuidance(let m)? = flow.presentation?.content { m } else { nil }
  }
  var isWorking: Bool {
    if case .working? = flow.presentation?.content { true } else { false }
  }

  func awaitConfirmation() async -> PairingConfirmationModel? {
    await drive { confirmation != nil }
    return confirmation
  }

  func awaitResult() async -> PairingResultModel? {
    await drive { result != nil }
    return result
  }

  /// Receives a token for `server` and confirms with the suggested name.
  func runToResult(_ server: ServerID) async -> PairingResultModel? {
    receive(server)
    guard await awaitConfirmation() != nil else { return nil }
    flow.confirm(displayName: confirmation?.displayName ?? "")
    return await awaitResult()
  }

  var outcomeLines: [String] { lines.filter { $0.hasPrefix("push.pair.outcome") } }
  var tokenIsLive: Bool { flow.debugLastToken?.isLive ?? false }
}

func snapshot(_ authorization: PermissionSnapshot.Authorization,
              _ setting: PermissionSnapshot.Setting = .enabled) -> PermissionSnapshot {
  PermissionSnapshot(authorization: authorization, lockScreen: setting, notificationCenter: setting,
                     alertStyle: setting, timeSensitive: setting)
}

// MARK: - Tests

@MainActor
@Suite("PairingFlow", .timeLimit(.minutes(1)))
struct PairingFlowTests {
  typealias H = PairingHarness

  @Test func invalidTokenIgnored() async {
    let h = await H()
    h.receive(H.a, String(repeating: "A", count: 21))
    h.receive(H.a, String(repeating: "A", count: 21) + "!")
    await h.drive(budget: .seconds(1))
    #expect(h.flow.presentation == nil)
    #expect(h.flow.currentStep == nil)
    #expect(h.center.requestedOptions.isEmpty)
    #expect(h.lane.jobs.isEmpty)
    #expect(h.outcomeLines.count == 2)
    #expect(h.outcomeLines.allSatisfy { $0.hasSuffix("mode=none outcome=invalidToken") })
    #expect(!h.lines.contains { $0.hasPrefix("push.pair.claimed") })
  }

  @Test func waitsForOnboardingModal() async {
    let h = await H()
    h.modal.on = true
    h.receive(H.a)
    await h.drive(budget: .seconds(2))
    #expect(h.flow.presentation == nil)
    #expect(h.flow.currentStep == .awaitingReadiness)
    h.modal.on = false
    #expect(await h.awaitConfirmation() != nil)
    #expect(h.lines.contains { $0.hasPrefix("push.pair.claimed server=") })
  }

  @Test func notReadyAfterBound() async {
    let h = await H()
    h.lane.started = false
    h.receive(H.a)
    await h.drive(budget: .seconds(9))
    #expect(h.flow.presentation == nil)
    let result = await h.awaitResult()
    #expect(result?.end == .notReady)
    #expect(result?.sheetResult.kind == .notReady)
    #expect(!h.tokenIsLive)
    #expect(h.lane.jobs.isEmpty)
  }

  @Test func noCapabilityNoPrompt() async {
    let h = await H(center: RecordingCenter(permission: snapshot(.notDetermined)))
    h.receive(H.c)
    let result = await h.awaitResult()
    #expect(result?.end == .notSetUpPrecheck)
    #expect(result?.sheetResult.kind == .redeem(.notSetUp, registration: nil))
    #expect(h.center.requestedOptions.isEmpty)
    #expect(h.lane.jobs.isEmpty)
    #expect(!h.tokenIsLive)
  }

  @Test func freshShowsEnable() async {
    let h = await H()
    h.receive(H.a)
    let model = await h.awaitConfirmation()
    #expect(model?.kind == .enable)
    #expect(model?.serverName == "pulse-a")
    #expect(h.flow.currentStep == .confirming(.fresh))
    #expect(h.flow.presentation?.sheetStep == .confirm(PairingConfirmation(kind: .enable(server: "pulse-a"),
                                                                            suggestedDisplayName: "iPhone")))
    #expect(h.flow.presentation?.isInteractivelyDismissible == true)
  }

  @Test func sameServerShowsRepair() async {
    let h = await H()
    h.lane.pushServer = H.a
    h.receive(H.a)
    let model = await h.awaitConfirmation()
    #expect(model?.kind == .repair)
    #expect(h.flow.presentation?.sheetStep == .confirm(PairingConfirmation(kind: .repair(server: "pulse-a"),
                                                                            suggestedDisplayName: "iPhone")))
  }

  @Test func otherServerShowsMove() async {
    let h = await H()
    h.lane.pushServer = H.a
    h.receive(H.b)
    let model = await h.awaitConfirmation()
    #expect(model?.kind == .move(fromName: "pulse-a"))
    #expect(h.flow.currentStep == .confirming(.move(from: PushServerKey(raw: H.a.raw))))
    #expect(h.flow.presentation?.sheetStep == .confirm(PairingConfirmation(
      kind: .move(from: "pulse-a", to: "pulse-b"), suggestedDisplayName: "iPhone")))
  }

  @Test func nameDefaultsToSanitisedModel() async {
    let h = await H(model: "iPhone 17 Pro 🚀")
    h.receive(H.a)
    let model = await h.awaitConfirmation()
    #expect(model?.displayName == "iPhone 17 Pro")
  }

  @Test(arguments: ["", String(repeating: "a", count: 65), "<x>"])
  func invalidNameBlocksConfirm(_ name: String) async {
    let h = await H()
    h.receive(H.a)
    guard let model = await h.awaitConfirmation() else {
      Issue.record("no confirmation")
      return
    }
    model.displayName = name
    #expect(model.problem != nil)
    #expect(!model.canConfirm)
    model.confirm()
    h.flow.confirm(displayName: name)
    await h.drive(budget: .seconds(1))
    #expect(h.flow.currentStep == .confirming(.fresh))
    #expect(h.confirmation === model)
    #expect(h.center.requestedOptions.isEmpty)
    #expect(h.lane.jobs.isEmpty)
  }

  @Test func nameTrimmedBeforeSend() async {
    let h = await H()
    h.receive(H.a)
    #expect(await h.awaitConfirmation() != nil)
    h.flow.confirm(displayName: "  Ops phone  ")
    let result = await h.awaitResult()
    #expect(h.lane.jobs.first?.displayName == "Ops phone")
    #expect(result?.sheetResult.displayName == "Ops phone")
  }

  @Test(arguments: [false, true])
  func declineDiscards(bySwipe: Bool) async {
    let h = await H(center: RecordingCenter(permission: snapshot(.notDetermined)))
    h.lane.pushServer = H.a
    h.receive(H.b)
    #expect(await h.awaitConfirmation() != nil)
    if bySwipe { h.flow.presentationSwipedAway() } else { h.flow.decline() }
    await h.drive(budget: .seconds(1)) { h.flow.currentStep == nil }
    #expect(h.flow.presentation == nil)
    #expect(h.flow.currentStep == nil)
    #expect(!h.tokenIsLive)
    #expect(h.center.requestedOptions.isEmpty)
    #expect(h.lane.jobs.isEmpty)
    #expect(h.lane.pushServer == H.a)
    #expect(h.outcomeLines == ["push.pair.outcome server=\(H.b.raw.uuidString) mode=move outcome=declined"])
  }

  @Test func promptsOnlyWhenNotDetermined() async {
    let undetermined = await H(center: RecordingCenter(permission: snapshot(.notDetermined)))
    let result = await undetermined.runToResult(H.a)
    #expect(result?.end == .redeem(.redeemed, registration: .ok))
    #expect(undetermined.center.requestedOptions == [[.alert, .sound, .badge]])
    #expect(undetermined.lines.contains("push.permission authorization=authorized requested=true"))

    let authorized = await H()
    #expect(await authorized.runToResult(H.a)?.end == .redeem(.redeemed, registration: .ok))
    #expect(authorized.center.requestedOptions.isEmpty)
    #expect(authorized.lines.contains("push.permission authorization=authorized requested=false"))
  }

  @Test func provisionalRequestsFull() async {
    let h = await H(center: RecordingCenter(permission: snapshot(.provisional)))
    #expect(await h.runToResult(H.a)?.end == .redeem(.redeemed, registration: .ok))
    #expect(h.center.requestedOptions == [[.alert, .sound, .badge]])
  }

  @Test func deniedShowsGuidanceAndDiscards() async {
    let h = await H(center: RecordingCenter(permission: snapshot(.denied)))
    h.receive(H.a)
    #expect(await h.awaitConfirmation() != nil)
    h.flow.confirm(displayName: "iPhone")
    await h.drive { h.guidance != nil }
    #expect(h.guidance?.settingsURL == URL(string: "app-settings:"))
    #expect(h.guidance?.serverName == "pulse-a")
    #expect(h.flow.presentation?.sheetStep == .permissionGuidance)
    #expect(h.flow.currentStep == .permissionGuidance)
    #expect(!h.tokenIsLive)
    #expect(h.center.requestedOptions.isEmpty)
    #expect(h.lane.jobs.isEmpty)
    h.flow.finish()
    #expect(h.flow.presentation == nil)
    #expect(h.flow.currentStep == nil)
    #expect(h.outcomeLines.count == 1)
    #expect(h.outcomeLines.first?.hasSuffix("mode=fresh outcome=permissionDenied") == true)
  }

  @Test(arguments: [RecordingCenter.Answer.refuse, .fail])
  func refusedPromptShowsGuidance(_ answer: RecordingCenter.Answer) async {
    let h = await H(center: RecordingCenter(permission: snapshot(.notDetermined), answer: answer))
    h.receive(H.a)
    #expect(await h.awaitConfirmation() != nil)
    h.flow.confirm(displayName: "iPhone")
    await h.drive { h.guidance != nil }
    #expect(h.guidance != nil)
    #expect(h.center.requestedOptions == [[.alert, .sound, .badge]])
    #expect(h.lines.contains("push.permission authorization=denied requested=true"))
    #expect(h.lane.jobs.isEmpty)
  }

  @Test func alertsOffCountsAsDenied() async {
    let h = await H(center: RecordingCenter(permission: snapshot(.authorized, .disabled)))
    h.receive(H.a)
    #expect(await h.awaitConfirmation() != nil)
    h.flow.confirm(displayName: "iPhone")
    await h.drive { h.guidance != nil }
    #expect(h.guidance != nil)
    #expect(h.center.requestedOptions.isEmpty)
    #expect(h.lane.jobs.isEmpty)
  }

  @Test func registersAfterGrant() async {
    let h = await H(center: RecordingCenter(permission: snapshot(.notDetermined)))
    var registeredAtEnqueue: [Int] = []
    var requestsAtEnqueue: [Int] = []
    h.lane.onEnqueue = { [registrar = h.registrar, center = h.center] _ in
      registeredAtEnqueue.append(registrar.registerCount)
      requestsAtEnqueue.append(center.requestedOptions.count)
    }
    h.receive(H.a)
    #expect(await h.awaitConfirmation() != nil)
    #expect(h.registrar.registerCount == 0)
    h.flow.confirm(displayName: "iPhone")
    #expect(await h.awaitResult() != nil)
    #expect(registeredAtEnqueue == [1])
    #expect(requestsAtEnqueue == [1])
    #expect(h.registrar.registerCount == 1)
  }

  @Test func pushServerChangedReclassifiesToFresh() async {
    let h = await H()
    h.lane.pushServer = H.a
    h.lane.script = [.dropped(.pushServerChanged)]
    h.lane.onEnqueue = { [lane = h.lane] _ in if lane.jobs.count == 1 { lane.pushServer = nil } }
    let result = await h.runToResult(H.b)
    #expect(result?.end == .redeem(.redeemed, registration: .ok))
    #expect(h.lane.jobs.map(\.mode) == [.move(from: PushServerKey(raw: H.a.raw)), .fresh])
    #expect(h.lane.jobs.last?.token.isTaken == true)
  }

  @Test func pushServerChangedToOtherReconfirms() async {
    let h = await H()
    h.lane.script = [.dropped(.pushServerChanged)]
    h.lane.onEnqueue = { [lane = h.lane] _ in lane.pushServer = H.b }
    h.receive(H.a)
    #expect(await h.awaitConfirmation()?.kind == .enable)
    h.flow.confirm(displayName: "Ops phone")
    await h.drive { h.confirmation?.kind == .move(fromName: "pulse-b") }
    #expect(h.flow.currentStep == .confirming(.move(from: PushServerKey(raw: H.b.raw))))
    #expect(h.confirmation?.displayName == "Ops phone")
    #expect(h.tokenIsLive)
    #expect(h.lane.jobs.count == 1)
  }

  @Test func serverRemovedDuringPrompt() async {
    let holder = Mutex<ConnectionStore?>(nil)
    let center = RecordingCenter(permission: snapshot(.notDetermined)) {
      let store = holder.withLock { $0 }
      await store?.remove(PairingHarness.a)
    }
    let h = await H(center: center)
    holder.withLock { $0 = h.store }
    let result = await h.runToResult(H.a)
    #expect(result?.end == .serverRemoved)
    #expect(result?.sheetResult.kind == .serverRemoved)
    #expect(result?.serverName == "pulse-a")
    #expect(h.lane.jobs.isEmpty)
    #expect(!h.tokenIsLive)
  }

  @Test func serverRemovedOnLane() async {
    let h = await H()
    h.lane.script = [.dropped(.serverRemoved)]
    let result = await h.runToResult(H.a)
    #expect(result?.end == .serverRemoved)
    #expect(result?.sheetResult.kind == .serverRemoved)
    #expect(h.lane.jobs.count == 1)
    #expect(!h.tokenIsLive)
  }

  @Test func presentationIdStable() async {
    let h = await H()
    h.lane.holding = true
    h.receive(H.a)
    #expect(await h.awaitConfirmation() != nil)
    let id = h.flow.presentation?.id
    h.flow.confirm(displayName: "iPhone")
    await h.drive { h.isWorking }
    #expect(h.flow.presentation?.id == id)
    #expect(h.flow.presentation?.isInteractivelyDismissible == false)
    #expect(h.flow.presentation?.sheetStep == .working(serverName: "pulse-a"))
    h.flow.presentationSwipedAway()
    #expect(h.isWorking)
    h.lane.holding = false
    #expect(await h.awaitResult() != nil)
    #expect(h.flow.presentation?.id == id)
  }

  @Test func modeClassification() {
    #expect(PairingFlow.mode(for: H.a, pushServer: nil) == .fresh)
    #expect(PairingFlow.mode(for: H.a, pushServer: H.a) == .repair)
    #expect(PairingFlow.mode(for: H.a, pushServer: H.b) == .move(from: PushServerKey(raw: H.b.raw)))
  }

  @Test func moveFailureReportsReleasedAndWarning() async {
    let h = await H()
    h.lane.pushServer = H.a
    h.lane.script = [.redeem(RedeemReport(outcome: .tokenRefused, registration: nil, oldReleased: true,
                                          oldServerMaySend: "pulse-a"))]
    let result = await h.runToResult(H.b)
    #expect(result?.end == .redeem(.tokenRefused, registration: nil))
    #expect(result?.pushNowOff == true)
    #expect(result?.sheetResult == PairingResult(kind: .redeem(.tokenRefused, registration: nil),
                                                 serverName: "pulse-b", displayName: "iPhone",
                                                 releasedServerName: "pulse-a", oldServerWarning: "pulse-a"))
    #expect(h.outcomeLines.count == 1)
    #expect(h.outcomeLines.first?.hasSuffix("mode=move outcome=tokenRefused") == true)
  }

  @Test func repairSuccessReleasesNothing() async {
    let h = await H()
    h.lane.pushServer = H.a
    h.lane.script = [.redeem(RedeemReport(outcome: .redeemed, registration: .transient(.apnsUnavailable),
                                          oldReleased: true, oldServerMaySend: nil))]
    let result = await h.runToResult(H.a)
    #expect(result?.sheetResult.kind == .redeem(.redeemed, registration: .transient(.apnsUnavailable)))
    #expect(result?.sheetResult.releasedServerName == nil)
    #expect(result?.sheetResult.isRedeemedNotRegistered == true)
    result?.done()
    #expect(h.flow.presentation == nil)
    #expect(h.outcomeLines.count == 1)
    #expect(h.outcomeLines.first?.hasSuffix("mode=repair outcome=redeemed") == true)
  }

  @Test func tokenNeverLogged() async throws {
    var lines: [String] = []
    let invalid = await H()
    invalid.receive(H.a, String(repeating: "A", count: 21))
    lines += invalid.lines

    let declined = await H()
    declined.receive(H.a)
    #expect(await declined.awaitConfirmation() != nil)
    var dumped = ""
    dump(declined.flow, to: &dumped)
    #expect(!dumped.contains(H.token))
    declined.flow.decline()
    lines += declined.lines

    let denied = await H(center: RecordingCenter(permission: snapshot(.denied)))
    denied.receive(H.a)
    #expect(await denied.awaitConfirmation() != nil)
    denied.flow.confirm(displayName: "iPhone")
    await denied.drive { denied.guidance != nil }
    lines += denied.lines

    let redeemed = await H()
    redeemed.lane.holding = true
    redeemed.receive(H.a)
    #expect(await redeemed.awaitConfirmation() != nil)
    redeemed.flow.confirm(displayName: "iPhone")
    await redeemed.drive { !redeemed.lane.jobs.isEmpty }
    let job = try #require(redeemed.lane.jobs.first)
    var jobDump = ""
    dump(job, to: &jobDump)
    #expect(!jobDump.contains(H.token))
    #expect(!String(describing: job).contains(H.token))
    #expect(!String(reflecting: job).contains(H.token))
    #expect(String(describing: job.token) == "<redacted>")
    #expect(String(reflecting: job.token) == "<redacted>")
    redeemed.lane.holding = false
    #expect(await redeemed.awaitResult() != nil)
    lines += redeemed.lines

    #expect(lines.count >= 8)
    #expect(!lines.contains { $0.contains(H.token) })
    #expect(!lines.contains { $0.contains("iPhone") })
  }

  @Test func oneOutcomeLogPerRun() async {
    let fresh = await H()
    _ = await fresh.runToResult(H.a)
    fresh.flow.finish()
    #expect(fresh.outcomeLines == ["push.pair.outcome server=\(H.a.raw.uuidString) mode=fresh outcome=redeemed"])

    let precheck = await H()
    precheck.receive(H.c)
    #expect(await precheck.awaitResult() != nil)
    precheck.flow.finish()
    #expect(precheck.outcomeLines == [
      "push.pair.outcome server=\(H.c.raw.uuidString) mode=none outcome=notSetUpPrecheck",
    ])

    let failed = await H()
    failed.lane.script = [.redeem(RedeemReport(outcome: .timedOut, registration: nil, oldReleased: false,
                                               oldServerMaySend: nil))]
    let result = await failed.runToResult(H.a)
    #expect(result?.sheetResult.displayName == "iPhone")
    failed.flow.presentationSwipedAway()
    #expect(failed.flow.presentation == nil)
    #expect(failed.outcomeLines == ["push.pair.outcome server=\(H.a.raw.uuidString) mode=fresh outcome=timedOut"])
  }

  // MARK: Second token, yield and swipe

  @Test func secondTokenCancelsPreCommit() async {
    let h = await H()
    h.receive(H.a)
    #expect(await h.awaitConfirmation()?.serverName == "pulse-a")
    let box1 = h.flow.debugLastToken
    let id1 = h.flow.presentation?.id
    h.receive(H.b)
    #expect(box1?.isLive == false)
    #expect(h.outcomeLines == ["push.pair.outcome server=\(H.a.raw.uuidString) mode=fresh outcome=superseded"])
    #expect(await h.awaitConfirmation()?.serverName == "pulse-b")
    #expect(h.flow.presentation?.id != id1)
    #expect(h.flow.currentStep == .confirming(.fresh))
    #expect(h.tokenIsLive)
    #expect(h.lane.jobs.isEmpty)
  }

  @Test func secondTokenWithdrawsQueuedJob() async {
    let h = await H()
    h.lane.holding = true
    h.receive(H.a)
    #expect(await h.awaitConfirmation() != nil)
    h.flow.confirm(displayName: "iPhone")
    await h.drive { h.lane.jobs.count == 1 }
    let box1 = h.lane.jobs.first?.token
    #expect(box1?.isTaken == false)
    h.receive(H.b)
    #expect(box1?.isLive == false)
    h.lane.holding = false
    await h.drive { h.confirmation?.serverName == "pulse-b" }
    #expect(h.confirmation?.serverName == "pulse-b")
    #expect(box1?.isTaken == false)
    #expect(h.outcomeLines == ["push.pair.outcome server=\(H.a.raw.uuidString) mode=fresh outcome=superseded"])
    #expect(h.lane.jobs.count == 1)
  }

  @Test func secondTokenQueuedAfterCommit() async {
    let h = await H()
    h.lane.holding = true
    h.lane.takeBeforeHold = true
    h.receive(H.a)
    #expect(await h.awaitConfirmation() != nil)
    h.flow.confirm(displayName: "iPhone")
    await h.drive { h.lane.jobs.first?.token.isTaken == true }
    let box1 = h.flow.debugLastToken
    h.receive(H.b)
    let box2 = h.flow.debugQueuedToken
    #expect(box2?.isLive == true)
    h.receive(H.a)
    let box3 = h.flow.debugQueuedToken
    #expect(box2?.isLive == false)
    #expect(box3?.isLive == true)
    #expect(box3 !== box2)
    #expect(h.flow.currentStep == .redeeming(.fresh))
    #expect(h.flow.debugLastToken === box1)
    h.lane.holding = false
    #expect(await h.awaitResult()?.end == .redeem(.redeemed, registration: .ok))
    #expect(h.flow.debugLastToken === box1)
    h.flow.finish()
    #expect(h.flow.debugLastToken === box3)
    #expect(h.flow.debugQueuedToken == nil)
    #expect(await h.awaitConfirmation()?.serverName == "pulse-a")
    #expect(h.outcomeLines == ["push.pair.outcome server=\(H.a.raw.uuidString) mode=fresh outcome=redeemed"])
  }

  @Test func yieldWithoutSheetDeliversAtOnce() async {
    let h = await H()
    var delivered = 0
    h.flow.yield { delivered += 1 }
    #expect(delivered == 1)
  }

  @Test func yieldBeforeCommit() async {
    let h = await H()
    h.receive(H.a)
    #expect(await h.awaitConfirmation() != nil)
    var delivered = 0
    h.flow.yield { delivered += 1 }
    #expect(h.flow.presentation == nil)
    #expect(h.flow.currentStep == nil)
    #expect(!h.tokenIsLive)
    #expect(delivered == 0)
    #expect(h.outcomeLines == ["push.pair.outcome server=\(H.a.raw.uuidString) mode=fresh outcome=superseded"])
    h.flow.presentationDidDismiss()
    #expect(delivered == 1)
    h.flow.presentationDidDismiss()
    await h.drive(budget: .seconds(2))
    #expect(delivered == 1)
    #expect(h.lane.jobs.isEmpty)
    #expect(h.center.requestedOptions.isEmpty)
  }

  @Test func yieldDuringRedeem() async {
    let h = await H()
    h.lane.holding = true
    h.lane.takeBeforeHold = true
    h.receive(H.a)
    #expect(await h.awaitConfirmation() != nil)
    h.flow.confirm(displayName: "iPhone")
    await h.drive { h.lane.jobs.first?.token.isTaken == true }
    #expect(h.isWorking)
    var delivered = 0
    h.flow.yield { delivered += 1 }
    #expect(h.flow.presentation == nil)
    #expect(h.flow.currentStep == .redeeming(.fresh))
    h.flow.presentationDidDismiss()
    #expect(delivered == 1)
    h.lane.holding = false
    await h.drive { h.flow.currentStep == nil }
    #expect(h.flow.currentStep == nil)
    #expect(h.flow.presentation == nil)
    #expect(h.outcomeLines == ["push.pair.outcome server=\(H.a.raw.uuidString) mode=fresh outcome=redeemed"])
    await h.drive(budget: .seconds(2))
    #expect(delivered == 1)
  }

  @Test func yieldFallback() async {
    let h = await H()
    h.receive(H.a)
    #expect(await h.awaitConfirmation() != nil)
    var delivered = 0
    h.flow.yield { delivered += 1 }
    var second = 0
    h.flow.yield { second += 1 }
    #expect(second == 0)
    await h.drive(budget: .milliseconds(900))
    #expect(delivered == 0)
    await h.drive(budget: .milliseconds(200)) { delivered == 1 }
    #expect(delivered == 1)
    #expect(second == 1)
    h.flow.presentationDidDismiss()
    await h.drive(budget: .seconds(2))
    #expect(delivered == 1)
    #expect(second == 1)
  }

  @Test func yieldOnResultFinishes() async {
    let h = await H()
    #expect(await h.runToResult(H.a) != nil)
    var delivered = 0
    h.flow.yield { delivered += 1 }
    #expect(h.flow.presentation == nil)
    #expect(h.flow.currentStep == nil)
    h.flow.presentationDidDismiss()
    #expect(delivered == 1)
    #expect(h.outcomeLines.count == 1)
  }

  @Test func swipeOnConfirmationDeclines() async {
    let h = await H(center: RecordingCenter(permission: snapshot(.notDetermined)))
    h.receive(H.a)
    #expect(await h.awaitConfirmation() != nil)
    h.flow.presentationSwipedAway()
    await h.drive(budget: .seconds(1)) { h.flow.currentStep == nil }
    #expect(h.flow.presentation == nil)
    #expect(!h.tokenIsLive)
    #expect(h.center.requestedOptions.isEmpty)
    #expect(h.lane.jobs.isEmpty)
    #expect(h.outcomeLines == ["push.pair.outcome server=\(H.a.raw.uuidString) mode=fresh outcome=declined"])
  }

  @Test func swipeOnResultFinishes() async {
    let h = await H()
    #expect(await h.runToResult(H.a) != nil)
    #expect(h.flow.currentStep == .showingResult(.redeem(.redeemed, registration: .ok)))
    h.flow.presentationSwipedAway()
    #expect(h.flow.presentation == nil)
    #expect(h.flow.currentStep == nil)
    #expect(h.outcomeLines == ["push.pair.outcome server=\(H.a.raw.uuidString) mode=fresh outcome=redeemed"])
  }

  @Test func requestAuthorizationHasOneCallSite() throws {
    var sites: [String] = []
    for file in try SourceTree.swiftFiles(under: "Packages/PulseApp/Sources/Notifications")
    where !file.path.contains("/Platform/") {
      for line in file.text.split(separator: "\n") where line.contains("requestAuthorization(") {
        sites.append(file.path)
        #expect(line.contains("[.alert, .sound, .badge]"))
      }
    }
    #expect(sites == ["Packages/PulseApp/Sources/Notifications/Pairing/PairingFlow.swift"])
  }
}

// MARK: - Mapping

@MainActor
@Suite("PairingFlow sheet mapping")
struct PairingSheetMappingTests {
  static func result(_ end: PairingFlowEnd, displayName: String? = "Ops phone") -> PairingResultModel {
    PairingResultModel(end: end, serverName: "pulse-a", displayName: displayName, releasedServerName: nil,
                       oldServerWarning: nil, done: {})
  }

  nonisolated static let otherOutcomes: [RedeemOutcome] = [
    .tokenRefused, .capReached, .rateLimited, .pushUnavailable, .notSetUp, .unreachable, .timedOut, .serverError,
    .storageFailed,
  ]

  @Test func redeemedOk() {
    #expect(Self.result(.redeem(.redeemed, registration: .ok)).sheetResult.kind
              == .redeem(.redeemed, registration: .ok))
  }

  @Test(arguments: [RegistrationOutcome.revoked, .capabilityLost, .transient(.apnsUnavailable)])
  func redeemedNotRegistered(_ registration: RegistrationOutcome) {
    let r = Self.result(.redeem(.redeemed, registration: registration)).sheetResult
    #expect(r.kind == .redeem(.redeemed, registration: registration))
    #expect(r.isRedeemedNotRegistered)
  }

  @Test(arguments: otherOutcomes)
  func otherOutcome(_ outcome: RedeemOutcome) {
    #expect(Self.result(.redeem(outcome, registration: nil)).sheetResult.kind
              == .redeem(outcome, registration: nil))
  }

  @Test func precheckReadsAsNotSetUp() {
    #expect(Self.result(.notSetUpPrecheck).sheetResult.kind == .redeem(.notSetUp, registration: nil))
  }

  @Test func serverRemovedAndNotReady() {
    #expect(Self.result(.serverRemoved).sheetResult.kind == .serverRemoved)
    let notReady = Self.result(.notReady, displayName: nil).sheetResult
    #expect(notReady.kind == .notReady)
    #expect(notReady.displayName == "")
    #expect(notReady.serverName == "pulse-a")
  }

  @Test func stepMapping() {
    let working = PairingWorkingModel(phase: .enabling, serverName: "pulse-a")
    let pending = PairingWorkingModel(phase: .waitingForPermission, serverName: "pulse-a")
    let guidance = PermissionGuidanceModel(serverName: "pulse-a", settingsURL: nil, done: {})
    let confirmation = PairingConfirmationModel(kind: .move(fromName: "pulse-b"), serverName: "pulse-a",
                                                displayName: "iPhone", decide: { _ in })
    func step(_ content: PairingPresentation.Content) -> PairingSheetStep {
      PairingPresentation(id: UUID(), content: content, isInteractivelyDismissible: true).sheetStep
    }
    #expect(step(.working(working)) == .working(serverName: "pulse-a"))
    #expect(step(.permissionPending(pending)) == .working(serverName: "pulse-a"))
    #expect(step(.permissionGuidance(guidance)) == .permissionGuidance)
    #expect(step(.confirmation(confirmation)) == .confirm(PairingConfirmation(
      kind: .move(from: "pulse-b", to: "pulse-a"), suggestedDisplayName: "iPhone")))
    #expect(step(.result(Self.result(.serverRemoved))) == .result(Self.result(.serverRemoved).sheetResult))
  }

  @Test func logLabels() {
    #expect(PairingFlowEnd.redeem(.storageFailed, registration: nil).logLabel == "storageFailed")
    #expect(PairingFlowEnd.notSetUpPrecheck.logLabel == "notSetUpPrecheck")
    #expect(PairingMode.move(from: PushServerKey(raw: UUID())).logLabel == "move")
    #expect(PermissionSnapshot.Authorization.ephemeral.logLabel == "ephemeral")
    for outcome in Self.otherOutcomes + [.redeemed] { #expect(outcome.logLabel == outcome.logName) }
    #expect(PairingFlowEnd.redeem(.redeemed, registration: .ok).isInfoLevel)
    #expect(PairingFlowEnd.declined.isInfoLevel)
    #expect(!PairingFlowEnd.redeem(.timedOut, registration: nil).isInfoLevel)
    #expect(!PairingFlowEnd.notReady.isInfoLevel)
  }
}

// MARK: - Helpers

@MainActor
@Suite("PairingFlow helpers", .timeLimit(.minutes(1)))
struct PairingFlowHelperTests {
  @MainActor @Observable final class Flag { var value = false }

  @Test func withTimeoutWorkWins() async {
    let clock = TestClock()
    let finished = await PairingFlow.withTimeout(.seconds(10), clock: clock) {}
    #expect(finished)
  }

  @Test func withTimeoutDeadlineWins() async {
    let clock = TestClock()
    let flag = Flag()
    let task = Task { @MainActor in
      await PairingFlow.withTimeout(.seconds(10), clock: clock) { @MainActor in
        await PairingFlow.awaitCondition { flag.value }
      }
    }
    #expect(await clock.waitForSleepers(1))
    await clock.advance(by: .seconds(10))
    #expect(await task.value == false)
    #expect(!flag.value)
  }

  @Test func awaitConditionResumesOnChange() async {
    let flag = Flag()
    let done = Flag()
    let task = Task { @MainActor in
      await PairingFlow.awaitCondition { flag.value }
      done.value = true
    }
    for _ in 0..<100 { await Task.yield() }
    #expect(!done.value)
    flag.value = true
    await task.value
    #expect(done.value)
  }

  @Test func awaitConditionEndsOnCancel() async {
    let flag = Flag()
    let task = Task { @MainActor in await PairingFlow.awaitCondition { flag.value } }
    for _ in 0..<100 { await Task.yield() }
    task.cancel()
    await task.value
    #expect(!flag.value)
  }
}
