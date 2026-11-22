import ConnectionStore
import Foundation
import PulseKit
import PulseTestSupport
import Testing
@testable import Onboarding

private typealias F = OnboardingFixtures

/// Builds a flow over a fake store and probe, recording `onFinish` calls and claimant deliveries.
@MainActor
final class FlowHarness {
  let store: FakeStore
  let probe: FakeProbe
  let pipeline: AddServerPipeline
  let broker: LinkParameterBroker
  let claims = ClaimRecorder()
  private(set) var finished: [AddResult] = []
  private(set) var flow: AddFlowModel!

  static let token = "AAAAAAAAAAAAAAAAAAAAAA"

  init(mode: AddFlowModel.Mode = .addFromSettings, store: FakeStore = FakeStore(),
       probe: FakeProbe = FakeProbe(.success(F.session()))) {
    self.store = store
    self.probe = probe
    pipeline = F.pipeline(store, probe)
    broker = LinkParameterBroker(clock: TestClock(), onProgrammerError: { _ in })
    broker.claim("pair", handler: claims.handler)
    flow = AddFlowModel(mode: mode, pipeline: pipeline, broker: broker) { [weak self] in
      self?.finished.append($0)
    }
  }

  var pairLink: ConnectLink { F.link(extras: ["pair": Self.token]) }

  /// Waits (bounded) until `condition` holds; the flow's work runs on the main actor.
  func settle(until condition: () -> Bool) async -> Bool {
    for _ in 0..<2_000 {
      if condition() { return true }
      await Task.yield()
    }
    return condition()
  }

  func settleFinished() async -> Bool { await settle { self.flow.phase.isFinished } }
}

@MainActor
@Suite("AddFlowModel", .timeLimit(.minutes(1)))
struct AddFlowModelTests {
  // MARK: Receive

  @Test("Scan success: a link moves choosing → confirming(new) and holds its retained extras")
  func scanSuccessConfirms() {
    let h = FlowHarness()
    h.flow.receive(.link(h.pairLink, origin: .scan))
    #expect(h.flow.phase == .confirming(.init(baseURL: F.base, origin: .scan, match: .new)))
    #expect(h.flow.isSheetVisible)
    #expect(h.broker.heldNames(h.flow.hold) == ["pair"])
    #expect(h.probe.calls.isEmpty)
    #expect(h.store.addCalls.isEmpty)
  }

  @Test("A bare address confirms with no hold")
  func baseConfirms() {
    let h = FlowHarness()
    h.flow.receive(.base(F.base))
    #expect(h.flow.phase == .confirming(.init(baseURL: F.base, origin: .manualEntry, match: .new)))
    #expect(h.flow.hold == nil)
  }

  @Test("An address already saved confirms as saved, active or not")
  func savedMatch() {
    let saved = F.saved(F.base, nickname: "Lab")
    let other = F.saved(F.other)
    let h = FlowHarness(store: FakeStore(servers: [saved, other], activeIndex: 1))
    h.flow.receive(.base(F.base))
    #expect(h.flow.phase == .confirming(.init(baseURL: F.base, origin: .manualEntry,
                                              match: .saved(saved.id, nickname: "Lab", isActive: false))))
    h.flow.receive(.base(F.other))
    #expect(h.flow.phase == .confirming(.init(baseURL: F.other, origin: .manualEntry,
                                              match: .saved(other.id, nickname: "Saved", isActive: true))))
  }

  @Test("Receiving a new source while confirming discards the previous hold")
  func receiveReplacesUnconfirmed() {
    let h = FlowHarness()
    h.flow.receive(.link(h.pairLink, origin: .scan))
    let first = h.flow.hold
    h.flow.receive(.link(F.link(F.other, extras: ["pair": "BBBBBBBBBBBBBBBBBBBBBB"]), origin: .external))
    #expect(h.broker.heldNames(first).isEmpty)
    #expect(h.broker.heldCount == 1)
    #expect(h.flow.phase == .confirming(.init(baseURL: F.other, origin: .external, match: .new)))
  }

  @Test("Unretained extras are never held")
  func unretainedDropped() {
    let h = FlowHarness()
    h.flow.receive(.link(F.link(extras: ["pair": FlowHarness.token, "foo": "bar"]), origin: .scan))
    #expect(h.broker.heldNames(h.flow.hold) == ["pair"])
  }

  // MARK: Confirm

  @Test("Confirm on a new server runs the add; .added hands off and finishes")
  func confirmAdds() async throws {
    let h = FlowHarness()
    h.flow.receive(.link(h.pairLink, origin: .scan))
    h.flow.confirm()
    #expect(h.flow.phase.isChecking)
    #expect(h.flow.isSheetVisible)
    #expect(await h.settleFinished())
    let id = try #require(h.store.servers.first?.id)
    #expect(h.flow.phase == .finished(.added(id)))
    #expect(h.finished == [.added(id)])
    #expect(h.claims.calls.count == 1)
    #expect(h.claims.calls.first?.server == id)
    #expect(h.claims.calls.first?.value == FlowHarness.token)
    #expect(h.broker.heldCount == 0)
  }

  @Test("An incompatible add also hands off")
  func confirmAddsIncompatible() async throws {
    let h = FlowHarness(probe: FakeProbe(.success(F.session(major: 99))))
    h.flow.receive(.link(h.pairLink, origin: .scan))
    h.flow.confirm()
    #expect(await h.settleFinished())
    guard case .finished(.addedIncompatible(let id, _)) = h.flow.phase else {
      Issue.record("expected addedIncompatible, got \(h.flow.phase)")
      return
    }
    #expect(h.claims.calls.map(\.server) == [id])
  }

  @Test("Switch on a saved, inactive server hands off, switches and finishes duplicate")
  func confirmSwitches() async {
    let saved = F.saved(F.base)
    let other = F.saved(F.other)
    let h = FlowHarness(store: FakeStore(servers: [saved, other], activeIndex: 1))
    h.flow.receive(.link(h.pairLink, origin: .scan))
    h.flow.confirm()
    #expect(h.claims.calls.map(\.server) == [saved.id])
    #expect(await h.settleFinished())
    #expect(h.flow.phase == .finished(.duplicate(saved.id)))
    #expect(h.store.switchCalls == [saved.id])
    #expect(h.probe.calls.isEmpty)
  }

  @Test("Continue on the active server hands off and finishes at once, switching nothing")
  func confirmContinues() {
    let saved = F.saved(F.base)
    let h = FlowHarness(store: FakeStore(servers: [saved], activeIndex: 0))
    h.flow.receive(.link(h.pairLink, origin: .scan))
    h.flow.confirm()
    #expect(h.flow.phase == .finished(.duplicate(saved.id)))
    #expect(h.finished == [.duplicate(saved.id)])
    #expect(h.claims.calls.map(\.server) == [saved.id])
    #expect(h.store.switchCalls.isEmpty)
  }

  @Test("confirm() is ignored outside .confirming")
  func confirmIgnored() {
    let h = FlowHarness()
    h.flow.confirm()
    #expect(h.flow.phase == .choosing)
    #expect(h.store.addCalls.isEmpty)
  }

  @Test("A duplicate found after confirm returns to the confirm sheet in saved form, keeping the hold")
  func duplicateAfterConfirm() async {
    let h = FlowHarness()
    h.flow.receive(.link(h.pairLink, origin: .scan))
    h.flow.confirm()
    let saved = F.saved(F.base)
    h.store.servers.append(saved)                   // saved meanwhile, before the add runs
    #expect(await h.settle { !h.flow.phase.isChecking })
    #expect(h.flow.phase == .confirming(.init(baseURL: F.base, origin: .scan,
                                              match: .saved(saved.id, nickname: "Saved", isActive: false))))
    #expect(h.broker.heldNames(h.flow.hold) == ["pair"])
    #expect(h.claims.calls.isEmpty)
  }

  // MARK: Save anyway

  @Test("A failed handshake moves to deciding; save anyway saves, hands off and finishes")
  func saveAnywayAdds() async throws {
    let h = FlowHarness(probe: FakeProbe(.failure(.unreachable(.refused))))
    h.flow.receive(.link(h.pairLink, origin: .scan))
    h.flow.confirm()
    #expect(await h.settle { !h.flow.phase.isChecking })
    guard case .deciding(_, let failure) = h.flow.phase else {
      Issue.record("expected deciding, got \(h.flow.phase)")
      return
    }
    #expect(failure == .unreachable)
    #expect(h.flow.isSheetVisible)
    #expect(h.store.addCalls.isEmpty)
    #expect(h.claims.calls.isEmpty)
    h.flow.saveAnyway()
    #expect(h.flow.phase.isChecking)
    #expect(await h.settleFinished())
    let id = try #require(h.store.servers.first?.id)
    #expect(h.flow.phase == .finished(.added(id)))
    #expect(h.claims.calls.map(\.server) == [id])
  }

  @Test("saveAnyway() is ignored outside .deciding")
  func saveAnywayIgnored() {
    let h = FlowHarness()
    h.flow.receive(.base(F.base))
    h.flow.saveAnyway()
    #expect(h.flow.phase == .confirming(.init(baseURL: F.base, origin: .manualEntry, match: .new)))
  }

  @Test("A save failure shows save.failed in the confirm sheet and keeps the hold")
  func saveFailedStaysConfirming() async {
    let h = FlowHarness()
    h.store.nextError = .keychain(-25300)
    h.flow.receive(.link(h.pairLink, origin: .scan))
    h.flow.confirm()
    #expect(await h.settle { !h.flow.phase.isChecking })
    #expect(h.flow.phase == .confirming(.init(baseURL: F.base, origin: .scan, match: .new)))
    #expect(h.flow.inlineError?.id == "save.failed")
    #expect(h.broker.heldNames(h.flow.hold) == ["pair"])
    h.flow.confirm()                                 // retry clears the error and succeeds
    #expect(h.flow.inlineError == nil)
    #expect(await h.settleFinished())
    #expect(h.claims.calls.count == 1)
  }

  // MARK: Cancel and dismissal

  @Test("Declining a switch (cancel in confirming(saved)) does not hand off")
  func declinedSwitch() async {
    let saved = F.saved(F.base)
    let h = FlowHarness(store: FakeStore(servers: [saved, F.saved(F.other)], activeIndex: 1))
    h.flow.receive(.link(h.pairLink, origin: .scan))
    h.flow.cancel()
    #expect(h.flow.phase == .finished(.cancelled))
    #expect(h.finished == [.cancelled])
    #expect(h.broker.heldCount == 0)
    #expect(h.claims.calls.isEmpty)
    #expect(h.store.switchCalls.isEmpty)
  }

  @Test("Cancel while checking discards the hold at once and saves nothing")
  func cancelWhileChecking() async {
    let h = FlowHarness(probe: FakeProbe(.success(F.session()), suspendUntilCancelled: true))
    h.flow.receive(.link(h.pairLink, origin: .scan))
    h.flow.confirm()
    #expect(await h.settle { !h.probe.calls.isEmpty })
    h.flow.cancel()
    #expect(h.broker.heldCount == 0)
    #expect(h.flow.phase == .finished(.cancelled))
    for _ in 0..<500 { await Task.yield() }
    #expect(h.store.addCalls.isEmpty)
    #expect(h.claims.calls.isEmpty)
    #expect(h.finished == [.cancelled])
  }

  @Test("First run: cancel returns to choosing instead of finishing")
  func firstRunCancelResets() {
    let h = FlowHarness(mode: .firstRun)
    h.flow.receive(.link(h.pairLink, origin: .scan))
    h.flow.cancel()
    #expect(h.flow.phase == .choosing)
    #expect(h.finished.isEmpty)
    #expect(h.broker.heldCount == 0)
  }

  @Test("Dismissal while confirming or deciding is abandonment: discard, no handoff")
  func dismissalAbandons() async {
    let h = FlowHarness()
    h.flow.receive(.link(h.pairLink, origin: .scan))
    h.flow.dismissed()
    #expect(h.flow.phase == .finished(.cancelled))
    #expect(h.broker.heldCount == 0)

    let d = FlowHarness(probe: FakeProbe(.failure(.unreachable(.refused))))
    d.flow.receive(.link(d.pairLink, origin: .scan))
    d.flow.confirm()
    #expect(await d.settle { !d.flow.phase.isChecking })
    d.flow.dismissed()
    #expect(d.flow.phase == .finished(.cancelled))
    #expect(d.broker.heldCount == 0)
    #expect(d.claims.calls.isEmpty)
    #expect(d.store.addCalls.isEmpty)
  }

  @Test("Dismissal while checking changes nothing; the add completes and hands off")
  func dismissalWhileCheckingContinues() async {
    let h = FlowHarness(mode: .firstRun)
    h.flow.receive(.link(h.pairLink, origin: .scan))
    h.flow.confirm()
    h.flow.dismissed()
    #expect(h.flow.phase.isChecking)
    #expect(await h.settleFinished())
    #expect(h.claims.calls.count == 1)
  }

  @Test("Dismissal while choosing cancels add mode only")
  func dismissalWhileChoosing() {
    let add = FlowHarness(mode: .addFromSettings)
    add.flow.dismissed()
    #expect(add.finished == [.cancelled])
    let first = FlowHarness(mode: .firstRun)
    first.flow.dismissed()
    #expect(first.flow.phase == .choosing)
    #expect(first.finished.isEmpty)
  }

  @Test("receive is ignored while checking")
  func receiveIgnoredWhileChecking() async {
    let h = FlowHarness(probe: FakeProbe(.success(F.session()), suspendUntilCancelled: true))
    h.flow.receive(.base(F.base))
    h.flow.confirm()
    h.flow.receive(.base(F.other))
    #expect(h.flow.phase == .checking(.init(baseURL: F.base, origin: .manualEntry, match: .new)))
    h.flow.cancel()
  }
}

// MARK: - Manual entry

@MainActor
@Suite("ManualEntrySubmission", .timeLimit(.minutes(1)))
struct ManualEntrySubmissionTests {
  @Test("Refusals and rejections yield their messages; nothing reaches the flow", arguments: [
    ("localhost:8080", "address.loopback"),
    ("http://pulse.example.com", "address.notHTTPS"),
    ("https://user:pw@pulse.example.com", "address.credentials"),
    ("pulse://connect?v=1&url=http%3A%2F%2Fpulse.example.com", "link.notHTTPS"),
    ("pulse://other", "link.wrongScheme"),
  ])
  func refused(text: String, id: String) {
    guard case .rejected(let message) = ManualEntrySubmission.evaluate(text) else {
      Issue.record("expected a rejection for \(text)")
      return
    }
    #expect(message.id == id)
  }

  @Test("A manual-entry refusal leaves the flow choosing; an accepted address confirms")
  func refusalThenAccept() {
    let h = FlowHarness()
    if case .accepted(let source) = ManualEntrySubmission.evaluate("localhost") { h.flow.receive(source) }
    #expect(h.flow.phase == .choosing)
    guard case .accepted(let source) = ManualEntrySubmission.evaluate("pulse.example.com:8443") else {
      Issue.record("expected acceptance")
      return
    }
    h.flow.receive(source)
    let expected = URL(string: "https://pulse.example.com:8443")!
    #expect(h.flow.phase == .confirming(.init(baseURL: expected, origin: .manualEntry, match: .new)))
  }

  @Test("A pasted connect link confirms with origin manualEntry")
  func pastedLink() {
    guard case .accepted(.link(let link, let origin)) = ManualEntrySubmission.evaluate(
      "pulse://connect?v=1&url=https%3A%2F%2Fpulse.example.com") else {
      Issue.record("expected a link")
      return
    }
    #expect(link.baseURL == F.base)
    #expect(origin == .manualEntry)
  }
}

// MARK: - Coordinator

@MainActor
@Suite("OnboardingCoordinator", .timeLimit(.minutes(1)))
struct OnboardingCoordinatorTests {
  struct Setup {
    let store: FakeStore
    let probe: FakeProbe
    let broker: LinkParameterBroker
    let coordinator: OnboardingCoordinator
    let claims: ClaimRecorder
  }

  func make(store: FakeStore = FakeStore(), probe: FakeProbe = FakeProbe(.success(F.session()))) -> Setup {
    let broker = LinkParameterBroker(clock: TestClock(), onProgrammerError: { _ in })
    let claims = ClaimRecorder()
    broker.claim("pair", handler: claims.handler)
    let coordinator = OnboardingCoordinator(pipeline: F.pipeline(store, probe), broker: broker,
                                            makeScanner: { StubCodeScanner(payloads: []) })
    return Setup(store: store, probe: probe, broker: broker, coordinator: coordinator, claims: claims)
  }

  func settle(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<2_000 { if condition() { return true }; await Task.yield() }
    return condition()
  }

  @Test("An external link opens a confirmation sheet and saves nothing without confirm")
  func externalLinkConfirms() async throws {
    let s = make()
    #expect(!s.coordinator.isPresentingConfirmation)
    s.coordinator.presentConnectLink(F.link(extras: ["pair": FlowHarness.token]), origin: .external)
    let flow = try #require(s.coordinator.externalFlow)
    #expect(flow.mode == .external)
    #expect(flow.phase == .confirming(.init(baseURL: F.base, origin: .external, match: .new)))
    #expect(s.coordinator.isPresentingConfirmation)
    for _ in 0..<500 { await Task.yield() }
    #expect(s.probe.calls.isEmpty)
    #expect(s.store.addCalls.isEmpty)
    #expect(s.store.switchCalls.isEmpty)
    #expect(s.claims.calls.isEmpty)

    flow.confirm()
    #expect(await settle { s.coordinator.externalFlow == nil })
    #expect(s.store.addCalls.count == 1)
    #expect(s.claims.calls.count == 1)
    #expect(!s.coordinator.isPresentingConfirmation)
  }

  @Test("Every route origin maps to the external add origin")
  func originsMapToExternal() throws {
    let s = make()
    s.coordinator.presentConnectLink(F.link(), origin: .inApp(operatorInitiated: true))
    let flow = try #require(s.coordinator.externalFlow)
    guard case .confirming(let context) = flow.phase else { Issue.record("not confirming"); return }
    #expect(context.origin == .external)
  }

  @Test("Dismissing the external sheet discards the link and clears the flow")
  func externalDismissed() {
    let s = make()
    s.coordinator.presentConnectLink(F.link(extras: ["pair": FlowHarness.token]), origin: .external)
    s.coordinator.externalSheetDismissed()
    #expect(s.coordinator.externalFlow == nil)
    #expect(s.broker.heldCount == 0)
    #expect(s.store.addCalls.isEmpty)
    #expect(s.claims.calls.isEmpty)
  }

  @Test("A second external link replaces an unconfirmed one")
  func secondLinkReplaces() throws {
    let s = make()
    s.coordinator.presentConnectLink(F.link(extras: ["pair": FlowHarness.token]), origin: .external)
    let flow = try #require(s.coordinator.externalFlow)
    s.coordinator.presentConnectLink(F.link(F.other), origin: .external)
    #expect(s.coordinator.externalFlow === flow)
    #expect(flow.phase == .confirming(.init(baseURL: F.other, origin: .external, match: .new)))
    #expect(s.broker.heldCount == 0)
  }

  @Test("An external link lands in the on-screen flow when there is one")
  func landsInActiveFlow() {
    let s = make()
    let active = s.coordinator.makeFlow(mode: .firstRun) { _ in }
    s.coordinator.activeFlow = active
    #expect(!s.coordinator.isPresentingConfirmation)
    s.coordinator.presentConnectLink(F.link(), origin: .external)
    #expect(s.coordinator.externalFlow == nil)
    #expect(active.phase == .confirming(.init(baseURL: F.base, origin: .external, match: .new)))
    #expect(s.coordinator.isPresentingConfirmation)
    active.cancel()
    #expect(!s.coordinator.isPresentingConfirmation)
  }

  @Test("A link arriving while a flow checks is queued and confirmed after that flow finishes")
  func queuedWhileChecking() async throws {
    let s = make()
    let active = s.coordinator.makeFlow(mode: .addFromSettings) { _ in }
    s.coordinator.activeFlow = active
    active.receive(.base(F.base))
    active.confirm()
    s.coordinator.presentConnectLink(F.link(F.other), origin: .external)
    #expect(s.coordinator.queued != nil)
    #expect(await settle { active.phase.isFinished })
    #expect(s.coordinator.queued == nil)
    let external = try #require(s.coordinator.externalFlow)
    #expect(external.phase == .confirming(.init(baseURL: F.other, origin: .external, match: .new)))
    #expect(s.store.addCalls.count == 1)            // only the confirmed one
  }

  @Test("isPresentingConfirmation tracks the active flow through checking and deciding")
  func presentingAcrossCheckingAndDeciding() async throws {
    let s = make(probe: FakeProbe(.failure(.unreachable(.refused))))
    let active = s.coordinator.makeFlow(mode: .addFromSettings) { _ in }
    s.coordinator.activeFlow = active
    #expect(active.phase == .choosing)
    #expect(!s.coordinator.isPresentingConfirmation)          // choosing: no sheet
    active.receive(.base(F.base))
    #expect(s.coordinator.isPresentingConfirmation)           // confirming
    active.confirm()
    #expect(active.phase.isChecking)
    #expect(s.coordinator.isPresentingConfirmation)           // checking: the sheet stays up
    #expect(await settle { !active.phase.isChecking })
    guard case .deciding = active.phase else { Issue.record("expected deciding, got \(active.phase)"); return }
    #expect(s.coordinator.isPresentingConfirmation)           // deciding: save-anyway sheet
    active.cancel()
    #expect(active.phase.isFinished)
    #expect(!s.coordinator.isPresentingConfirmation)          // finished: no sheet
  }

  @Test("isPresentingConfirmation stays true while an external flow checks")
  func presentingWhileExternalChecks() throws {
    let s = make(probe: FakeProbe(.success(F.session()), suspendUntilCancelled: true))
    s.coordinator.presentConnectLink(F.link(), origin: .external)
    let flow = try #require(s.coordinator.externalFlow)
    flow.confirm()
    #expect(flow.phase.isChecking)
    #expect(s.coordinator.isPresentingConfirmation)
    flow.cancel()
  }
}
