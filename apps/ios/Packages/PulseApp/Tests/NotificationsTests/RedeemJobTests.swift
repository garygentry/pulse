import ConnectionStore
import Foundation
import NotificationsCore
import PulseKit
import PulseMock
import Testing
@testable import Notifications

/// The redeem job against PulseMock on loopback: lane-entry checks, the token hand-off, the report, and readiness.
@MainActor
@Suite("Redeem job", .serialized, .timeLimit(.minutes(1)))
struct RedeemJobTests {
  /// A placeholder token matching the pairing-token pattern (22 `A`s).
  static let token = String(repeating: "A", count: 22)

  func job(_ server: ServerID, mode: PairingMode, box: PairingTokenBox = PairingTokenBox(token)) -> PairingRedeemJob {
    PairingRedeemJob(token: box, server: server, displayName: "iPhone", mode: mode, permission: .grantedForStub)
  }

  @Test("A mode that disagrees with the push server drops the job without taking the token")
  func modeMismatchDropsWithoutTakingToken() async throws {
    let h = try await PushMockHarness.start()
    defer { Task { await h.stop() } }
    let box = PairingTokenBox(Self.token)
    let result = await h.controller.enqueue(.redeem(job(h.serverID, mode: .repair, box: box)))
    #expect(result == .dropped(.pushServerChanged))
    #expect(box.isTaken == false)
    #expect(box.isLive)
    #expect(h.requests(.pairingRedeem).isEmpty)
  }

  @Test("A withdrawn token drops the job before any request")
  func withdrawnTokenDrops() async throws {
    let h = try await PushMockHarness.start()
    defer { Task { await h.stop() } }
    let box = PairingTokenBox(Self.token)
    box.discard()
    let result = await h.controller.enqueue(.redeem(job(h.serverID, mode: .fresh, box: box)))
    #expect(result == .dropped(.tokenWithdrawn))
    #expect(h.requests(.pairingRedeem).isEmpty)
    #expect(h.controller.machine == .initial)
  }

  @Test("A target being removed drops the job without taking the token")
  func pendingRemovalTargetDrops() async throws {
    let h = try await PushMockHarness.start()
    defer { Task { await h.stop() } }
    let gate = Gate()
    h.store.register(removalParticipant: BlockingParticipant(gate: gate))
    let id = h.serverID
    let removal = Task { await h.store.remove(id) }
    #expect(await mainEventually { h.store.pendingRemovals.contains(id) })

    let box = PairingTokenBox(Self.token)
    let result = await h.controller.enqueue(.redeem(job(id, mode: .fresh, box: box)))
    #expect(result == .dropped(.serverRemoved))
    #expect(box.isTaken == false)
    #expect(h.requests(.pairingRedeem).isEmpty)
    await gate.open()
    await removal.value
  }

  @Test("A target that is not saved drops the job")
  func unsavedTargetDrops() async throws {
    let h = try await PushMockHarness.start()
    defer { Task { await h.stop() } }
    let box = PairingTokenBox(Self.token)
    let result = await h.controller.enqueue(.redeem(job(ServerID(raw: UUID()), mode: .fresh, box: box)))
    #expect(result == .dropped(.serverRemoved))
    #expect(box.isTaken == false)
    #expect(h.requests(.pairingRedeem).isEmpty)
  }

  @Test("A fresh redeem stores the pairing, publishes enabled and waits for the first registration")
  func freshRedeemReportIncludesRegistration() async throws {
    let h = try await PushMockHarness.start()
    defer { Task { await h.stop() } }
    h.controller.setAPNsToken(StubPlatform.placeholderToken, hex: PairingFixtures.apnsTokenHex)
    h.defaults.update { $0.pendingRemovedNotice = RemovedNotice(nickname: "pulse-a", at: PushMockHarness.now) }

    let box = PairingTokenBox(Self.token)
    let result = await h.controller.enqueue(.redeem(job(h.serverID, mode: .fresh, box: box)))
    #expect(result == .redeem(RedeemReport(outcome: .redeemed, registration: .ok, oldReleased: false,
                                           oldServerMaySend: nil)))
    #expect(box.isTaken)
    #expect(h.requests(.pairingRedeem).count == 1)
    #expect(h.requests(.deviceRegister).count == 1)
    #expect(h.controller.machine.phase == .registered)
    #expect(h.controller.machine.server == h.key)
    #expect(h.controller.pushServer == h.serverID)
    #expect(try h.pairingStore.credential(for: h.serverID) != nil)
    let record = try #require(try h.storedRecord())
    #expect(record.displayName == "iPhone")
    #expect(record.confirmedPreferences == NotificationPreferences.defaults)
    #expect(h.published == [.enabled(h.serverID)])
    #expect(h.defaults.value.pendingRemovedNotice == nil)
    #expect(h.defaults.value.epochs.last?.server == h.key)
  }

  @Test("A move whose old server is unreachable releases it, warns, and redeems on the new server")
  func moveWithOldUnreachableReportsOldServerMaySend() async throws {
    let h = try await PushMockHarness.start(nickname: "B", extraServers: ["A"])
    defer { Task { await h.stop() } }
    let a = h.server(named: "A")
    let keyA = PushServerKey(a.id)
    try PairingFixtures.seedPairing(store: h.store, server: a.id)
    h.controller.setAPNsToken(StubPlatform.placeholderToken, hex: PairingFixtures.apnsTokenHex)
    await h.controller.lane.run { [controller = h.controller] in
      var ticket = Ticket(generation: controller.machine.generation)
      await controller.dispatch(.located(keyA, suspended: false), ticket: &ticket, op: "test")
    }
    #expect(h.controller.pushServer == a.id)
    try await h.extraMocks[0].apply(.unreachable)

    let result = await h.controller.enqueue(.redeem(job(h.serverID, mode: .move(from: keyA))))
    #expect(result == .redeem(RedeemReport(outcome: .redeemed, registration: .ok, oldReleased: true,
                                           oldServerMaySend: "A")))
    #expect(h.defaults.value.pendingWarnings.map(\.kind) == [.oldServerMaySend(nickname: "A")])
    #expect(try h.pairingStore.credential(for: a.id) == nil)
    #expect(try h.pairingStore.credential(for: h.serverID) != nil)
    #expect(h.published == [.moved(from: a.id, to: nil), .enabled(h.serverID)])
    #expect(h.controller.machine.phase == .registered)
    #expect(h.controller.pushServer == h.serverID)
  }

  @Test("A failed Keychain write gives the new credential back to the server and ends off")
  func storageFailedDeletesWithNewCredential() async throws {
    let h = try await PushMockHarness.start()
    defer { Task { await h.stop() } }
    h.controller.setAPNsToken(StubPlatform.placeholderToken, hex: PairingFixtures.apnsTokenHex)
    h.secure.failWrites(endingWith: "push/credential")

    let result = await h.controller.enqueue(.redeem(job(h.serverID, mode: .fresh)))
    #expect(result == .redeem(RedeemReport(outcome: .storageFailed, registration: nil, oldReleased: false,
                                           oldServerMaySend: nil)))
    let deletes = h.requests(.deviceRemove)
    #expect(deletes.count == 1)
    #expect(deletes.first?.authorization.matchesIssuedCredential == true)
    #expect(deletes.first?.status == 204)
    #expect(h.requests(.deviceRegister).isEmpty)
    #expect(try h.pairingStore.credential(for: h.serverID) == nil)
    #expect(try h.storedRecord() == nil)
    #expect(h.controller.machine.phase == .off)
    #expect(h.controller.machine.server == nil)
    #expect(h.published.isEmpty)
  }

  @Test("waitUntilStarted returns once markStarted ran, and at once afterwards")
  func waitUntilStartedReturnsAfterMarkStarted() async throws {
    let h = try await PushMockHarness.start()
    defer { Task { await h.stop() } }
    let c = h.controller
    let flag = Flag()
    let waiter = Task { @MainActor in
      await c.waitUntilStarted()
      flag.value = true
    }
    for _ in 0..<50 { await Task.yield() }
    #expect(flag.value == false)
    c.markStarted()
    await waiter.value
    #expect(flag.value)
    await c.waitUntilStarted()
    #expect(c.isStarted)
  }

  @Test("waitUntilStarted returns early when its task is cancelled")
  func waitUntilStartedReturnsOnCancel() async throws {
    let h = try await PushMockHarness.start()
    defer { Task { await h.stop() } }
    let c = h.controller
    let waiter = Task { @MainActor in await c.waitUntilStarted() }
    for _ in 0..<50 { await Task.yield() }
    waiter.cancel()
    await waiter.value
    #expect(c.isStarted == false)

    // Already cancelled before waiting.
    let early = Task { @MainActor in
      withUnsafeCurrentTask { $0?.cancel() }
      await c.waitUntilStarted()
    }
    await early.value
    #expect(c.isStarted == false)
  }
}

/// A main-actor boolean.
@MainActor
private final class Flag {
  var value = false
}

/// Opens once; waiters before and after resume.
private actor Gate {
  private var isOpen = false
  private var waiters: [CheckedContinuation<Void, Never>] = []

  func wait() async {
    if isOpen { return }
    await withCheckedContinuation { waiters.append($0) }
  }

  func open() {
    isOpen = true
    for w in waiters { w.resume() }
    waiters = []
  }
}

/// Holds a removal in progress until the gate opens.
private struct BlockingParticipant: ServerRemovalParticipant {
  let gate: Gate
  func prepareForRemoval(of server: ServerID) async { await gate.wait() }
}
