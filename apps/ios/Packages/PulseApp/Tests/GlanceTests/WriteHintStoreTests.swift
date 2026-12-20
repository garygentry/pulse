@testable import ConnectionStore
import Foundation
import GlanceCore
import PulseKit
import PulseTestSupport
import Testing
@testable import Glance
@testable import Notifications

/// A started in-memory store with three saved servers on loopback ports nothing listens on. "Home" is active (its
/// failed handshake is the store's own business); "Lab" carries a seeded handshake and is the push server; "Spare"
/// never handshakes.
@MainActor
final class WriteHintHarness {
  nonisolated static let t0 = Date(timeIntervalSince1970: 1_767_225_600)
  nonisolated static let now = Date(timeIntervalSince1970: 1_767_229_200)
  nonisolated static let seededDevice = DeviceWriteHintRecord(ack: true, silence: true, denial: nil, at: t0)

  let store: ConnectionStore
  let identity: DeviceIdentityProvider
  let hints: WriteHintStore
  let lab: ServerID
  let spare: ServerID
  let handshake: HandshakeRecord

  init() async {
    store = ConnectionStore.inMemory(servers: [
      (baseURL: URL(string: "https://127.0.0.1:9")!, nickname: "Home"),
      (baseURL: URL(string: "https://127.0.0.1:19")!, nickname: "Lab"),
      (baseURL: URL(string: "https://127.0.0.1:29")!, nickname: "Spare"),
    ], clock: TestClock())
    await store.start()
    lab = store.servers.first { $0.nickname == "Lab" }!.id
    spare = store.servers.first { $0.nickname == "Spare" }!.id
    handshake = HandshakeRecord(outcome: .known(.compatible), contract: ContractVersion(major: 1, minor: 2),
                                capabilities: ["push", "writes"], at: Self.t0, device: Self.seededDevice)
    await store.recordHandshake(handshake, for: lab)
    identity = DeviceIdentityProvider(
      pairingStore: PairingStore(attachments: ServerAttachmentStore(secureStore: InMemorySecureStore())))
    hints = WriteHintStore(store: store, identity: identity, wallClock: { WriteHintHarness.now })
  }

  func makePushServer(_ server: ServerID?) {
    identity.update(server.map {
      DeviceIdentity(server: $0, deviceID: DeviceID(validating: "dev_AAAAAAAAAAA")!, displayName: "iPhone",
                     status: .on, environment: .sandbox, lastRefreshAt: nil)
    })
  }

  /// Lets observation callbacks (hopped through a main-actor task) run.
  func settle() async {
    for _ in 0..<200 { await Task.yield() }
  }
}

@MainActor
@Suite("WriteHintStore", .timeLimit(.minutes(1)))
struct WriteHintStoreTests {
  nonisolated static let effects: [(WriteOutcome, WriteDenial)] = [
    (.refused(.server(.untrustedIdentity)), .refused(.untrustedIdentity)),
    (.refused(.server(.deviceUnauthorized)), .refused(.deviceUnauthorized)),
    (.refused(.server(.capabilityFalse)), .refused(.capabilityFalse)),
    (.refused(.server(.writePathDegraded)), .refused(.writePathDegraded)),
    (.refused(.crossOrigin), .crossOrigin),
    (.refused(.proxy), .proxyRefused),
  ]

  @Test("Each hint effect persists ack:false/silence:false with the denial, keeping the handshake's at",
        arguments: 0..<effects.count)
  func hintEffectPersists(_ index: Int) async throws {
    let (outcome, denial) = Self.effects[index]
    #expect(outcome.hintEffect == denial)
    let h = await WriteHintHarness()
    #expect(await h.hints.record(outcome, on: h.lab))
    let stored = try #require(h.store.server(h.lab)?.lastHandshake)
    #expect(stored.at == WriteHintHarness.t0)
    #expect(stored.outcome == h.handshake.outcome)
    #expect(stored.contract == h.handshake.contract)
    #expect(stored.capabilities == h.handshake.capabilities)
    #expect(stored.device == DeviceWriteHintRecord(ack: false, silence: false, denial: denial.stableString,
                                                   at: WriteHintHarness.now))
    #expect(h.hints.hint(for: h.lab) == DeviceWriteHint(ack: false, silence: false, denial: denial,
                                                        at: WriteHintHarness.now))
  }

  @Test("A repeat refusal is a no-op returning false")
  func repeatIsNoOp() async {
    let h = await WriteHintHarness()
    #expect(await h.hints.record(.refused(.server(.untrustedIdentity)), on: h.lab))
    #expect(await h.hints.record(.refused(.server(.untrustedIdentity)), on: h.lab) == false)
    #expect(await h.hints.record(.refused(.crossOrigin), on: h.lab))
  }

  @Test("Outcomes without a hint effect change nothing")
  func noEffect() async {
    let h = await WriteHintHarness()
    for outcome: WriteOutcome in [.applied(nil), .alreadyInFlight, .timedOut, .unreachable, .failed(.server),
                                  .notPermitted(.pushOff), .invalid(.noteTooLong)] {
      #expect(await h.hints.record(outcome, on: h.lab) == false)
    }
    #expect(h.store.server(h.lab)?.lastHandshake?.device == WriteHintHarness.seededDevice)
  }

  @Test("No handshake, or an unsaved server → false")
  func noHandshake() async {
    let h = await WriteHintHarness()
    #expect(await h.hints.record(.refused(.server(.untrustedIdentity)), on: h.spare) == false)
    #expect(h.store.server(h.spare)?.lastHandshake == nil)
    #expect(await h.hints.record(.refused(.server(.untrustedIdentity)), on: ServerID.make()) == false)
  }

  @Test("A server refusal calls onServerRefusal; client-observed refusals do not")
  func serverRefusalCallback() async {
    let h = await WriteHintHarness()
    var refused: [ServerID] = []
    h.hints.onServerRefusal = { refused.append($0) }
    #expect(await h.hints.record(.refused(.crossOrigin), on: h.lab))
    #expect(await h.hints.record(.refused(.proxy), on: h.lab))
    #expect(refused.isEmpty)
    #expect(await h.hints.record(.refused(.server(.deviceUnauthorized)), on: h.lab))
    #expect(refused == [h.lab])
    #expect(await h.hints.record(.refused(.server(.deviceUnauthorized)), on: h.lab) == false)
    #expect(refused == [h.lab])
  }

  @Test("onChange fires exactly once per effective change")
  func onChangeOncePerChange() async {
    let h = await WriteHintHarness()
    var count = 0
    h.hints.onChange = { count += 1 }
    h.hints.start()
    h.hints.start()
    await h.settle()
    #expect(count == 0)

    #expect(await h.hints.record(.refused(.server(.untrustedIdentity)), on: h.lab))
    await h.settle()
    #expect(count == 1)

    // A repeat refusal and a handshake with the same device but a new `at` change no hint.
    #expect(await h.hints.record(.refused(.server(.untrustedIdentity)), on: h.lab) == false)
    var same = h.store.server(h.lab)!.lastHandshake!
    same = HandshakeRecord(outcome: same.outcome, contract: same.contract, capabilities: same.capabilities,
                           at: WriteHintHarness.now, device: same.device)
    await h.store.recordHandshake(same, for: h.lab)
    await h.settle()
    #expect(count == 1)

    #expect(await h.hints.record(.refused(.crossOrigin), on: h.lab))
    await h.settle()
    #expect(count == 2)

    // The push server changing is an effective change too.
    h.makePushServer(h.lab)
    await h.settle()
    #expect(count == 3)
    h.makePushServer(h.lab)
    await h.settle()
    #expect(count == 3)
  }

  @Test("pushServerHint: nil while push is off; a push server without a hint is unknown")
  func pushServerHint() async {
    let h = await WriteHintHarness()
    #expect(h.hints.pushServerHint() == nil)
    h.makePushServer(h.spare)
    let unknown = h.hints.pushServerHint()
    #expect(unknown?.server == h.spare)
    #expect(unknown?.hint == .unknown(at: WriteHintHarness.now))
    h.makePushServer(h.lab)
    #expect(h.hints.pushServerHint()?.hint == DeviceWriteHint(WriteHintHarness.seededDevice))
  }

  @Test("allHints holds only servers whose handshake carries a device")
  func allHints() async {
    let h = await WriteHintHarness()
    #expect(h.hints.allHints() == [GlanceServerKey(h.lab): DeviceWriteHint(WriteHintHarness.seededDevice)])
  }
}
