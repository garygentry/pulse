import ConnectionStore
import Foundation
import PulseKit
import Testing
@testable import Onboarding

@MainActor
@Suite("AddServerPipeline")
struct AddServerPipelineTests {
  typealias F = OnboardingFixtures

  /// One row of the probe-outcome table.
  struct Row: Sendable, CustomTestStringConvertible {
    let name: String
    let probe: Result<SessionPayload, PulseError>
    /// `nil` when nothing is saved.
    let recorded: HandshakeRecord.Outcome?
    let expect: @Sendable (ServerID?) -> AddResult
    var testDescription: String { name }
  }

  nonisolated static let rows: [Row] = [
    Row(name: "compatible", probe: .success(F.session()), recorded: .compatible, expect: { .added($0!) }),
    Row(name: "serverTooOld (minor)", probe: .success(F.session(major: 0, minor: 9)), recorded: .serverTooOld,
        expect: { .addedIncompatible($0!, .updateServer) }),
    Row(name: "serverTooOld (no contract)", probe: .success(F.session(contract: false)), recorded: .serverTooOld,
        expect: { .addedIncompatible($0!, .updateServer) }),
    Row(name: "clientTooOld", probe: .success(F.session(major: 2)), recorded: .clientTooOld,
        expect: { .addedIncompatible($0!, .updateApp) }),
    Row(name: "unreachable", probe: .failure(.unreachable(.refused)), recorded: nil,
        expect: { _ in .needsDecision(.unreachable) }),
    Row(name: "timeout", probe: .failure(.timeout), recorded: nil, expect: { _ in .needsDecision(.unreachable) }),
    Row(name: "certificateUntrusted", probe: .failure(.certificateUntrusted), recorded: nil,
        expect: { _ in .needsDecision(.certificateNotTrusted) }),
    Row(name: "nonPulse", probe: .failure(.nonPulse(.unauthorized(status: 401))), recorded: nil,
        expect: { _ in .needsDecision(.nonPulse) }),
    Row(name: "server", probe: .failure(.server(status: 500, code: .known(.cycleBuildFailed), message: "boom",
                                                retryAfter: nil)),
        recorded: nil, expect: { _ in .needsDecision(.serverUnhealthy(.api(code: "CYCLE_BUILD_FAILED", message: "boom"))) }),
    Row(name: "notReady", probe: .failure(.notReady), recorded: nil,
        expect: { _ in .needsDecision(.serverUnhealthy(.api(code: "NOT_READY", message: ""))) }),
    Row(name: "bundle", probe: .failure(.bundle(kind: .unknown("weird"), message: "bad")), recorded: nil,
        expect: { _ in .needsDecision(.serverUnhealthy(.bundle(kind: "weird", message: "bad"))) }),
    Row(name: "decoding", probe: .failure(.decoding(DecodingDiagnostics(operation: .session, codingPath: "x",
                                                                         kind: "keyNotFound"))),
        recorded: nil, expect: { _ in .needsDecision(.serverUnhealthy(.decoding)) }),
    Row(name: "incompatible (defensive)", probe: .failure(.incompatible(.clientTooOld)), recorded: .clientTooOld,
        expect: { .addedIncompatible($0!, .updateApp) }),
    Row(name: "cancelled", probe: .failure(.cancelled), recorded: nil, expect: { _ in .cancelled }),
  ]

  @Test("Outcome table", arguments: rows)
  func outcomeTable(_ row: Row) async {
    let store = FakeStore()
    let probe = FakeProbe(row.probe)
    let result = await F.pipeline(store, probe).add(.base(F.base))
    #expect(probe.calls == [F.base])
    if let recorded = row.recorded {
      #expect(store.addCalls.count == 1)
      let call = store.addCalls.first
      #expect(call?.baseURL == F.base)
      #expect(call?.activate == true)
      #expect(call?.nickname == nil)
      #expect(call?.handshake?.outcome == .known(recorded))
      #expect(call?.handshake?.at == F.at)
      #expect(result == row.expect(store.servers.first?.id))
    } else {
      #expect(store.addCalls.isEmpty)
      #expect(result == row.expect(nil))
    }
  }

  @Test("A compatible add records contract and capabilities")
  func compatibleRecord() async {
    let store = FakeStore()
    _ = await F.pipeline(store, FakeProbe(.success(F.session(minor: 3, capabilities: ["push", "x-new"]))))
      .add(.link(F.link(), origin: .scan))
    let record = store.addCalls.first?.handshake
    #expect(record?.contract == ContractVersion(major: 1, minor: 3))
    #expect(record?.capabilities == ["push", "x-new"])
  }

  @Test("A saved address is a duplicate without a probe")
  func duplicateSkipsProbe() async {
    let saved = F.saved(F.base)
    let store = FakeStore(servers: [saved])
    let probe = FakeProbe(.success(F.session()))
    let pipeline = F.pipeline(store, probe)
    #expect(await pipeline.add(.base(F.base)) == .duplicate(saved.id))
    #expect(await pipeline.add(.link(F.link(), origin: .external)) == .duplicate(saved.id))
    #expect(probe.calls.isEmpty)
    #expect(store.addCalls.isEmpty)
    #expect(pipeline.match(for: F.base)?.id == saved.id)
    #expect(pipeline.match(for: F.other) == nil)
  }

  @Test("alreadySaved from the store is a duplicate")
  func alreadySaved() async {
    let store = FakeStore()
    let id = ServerID.make()
    store.nextAlreadySaved = id
    #expect(await F.pipeline(store, FakeProbe(.success(F.session()))).add(.base(F.base)) == .duplicate(id))
  }

  nonisolated static let failures: [AddFailure] = [
    .unreachable, .certificateNotTrusted, .nonPulse,
    .serverUnhealthy(.api(code: "NOT_READY", message: "")),
    .serverUnhealthy(.api(code: "CYCLE_BUILD_FAILED", message: "m")),
    .serverUnhealthy(.bundle(kind: "missing", message: "m")),
    .serverUnhealthy(.decoding), .serverUnhealthy(.nonPulse),
  ]

  @Test("saveAnyway records the mapped outcome without a contract", arguments: failures)
  func saveAnyway(_ failure: AddFailure) async {
    let store = FakeStore()
    let probe = FakeProbe(.failure(.timeout))
    let result = await F.pipeline(store, probe).saveAnyway(.base(F.base), failure: failure)
    let expected: HandshakeRecord.Outcome = switch failure {
    case .unreachable: .unreachable
    case .certificateNotTrusted: .certificateNotTrusted
    case .nonPulse: .nonPulse
    case .serverUnhealthy(.api(code: "NOT_READY", _)): .serverStarting
    case .serverUnhealthy: .serverUnhealthy
    }
    #expect(probe.calls.isEmpty)
    #expect(store.addCalls.count == 1)
    #expect(store.addCalls.first?.handshake == HandshakeRecord(outcome: .known(expected), contract: nil,
                                                               capabilities: [], at: F.at))
    #expect(store.addCalls.first?.activate == true)
    #expect(result == .added(store.servers[0].id))
  }

  @Test("A store error is saveFailed")
  func saveFailed() async {
    let store = FakeStore()
    store.nextError = .keychain(-25300)
    #expect(await F.pipeline(store, FakeProbe(.success(F.session()))).add(.base(F.base))
            == .saveFailed(.keychain(-25300)))
    store.nextError = .keychain(-25300)
    #expect(await F.pipeline(store, FakeProbe(.success(F.session())))
      .saveAnyway(.base(F.base), failure: .unreachable) == .saveFailed(.keychain(-25300)))
  }

  @Test("Unsafe bare addresses are refused before any request")
  func refused() async {
    let store = FakeStore()
    let probe = FakeProbe(.success(F.session()))
    let pipeline = F.pipeline(store, probe)
    #expect(await pipeline.add(.base(URL(string: "http://pulse.example.com")!)) == .refused(.notHTTPS))
    #expect(await pipeline.add(.base(URL(string: "https://localhost")!)) == .refused(.loopback))
    #expect(await pipeline.add(.base(URL(string: "http://127.0.0.1")!)) == .refused(.notHTTPS))
    #expect(await pipeline.saveAnyway(.base(URL(string: "https://localhost")!), failure: .unreachable)
            == .refused(.loopback))
    #expect(probe.calls.isEmpty)
    #expect(store.addCalls.isEmpty)
  }

  @Test("Cancelling during the probe saves nothing")
  func cancelDuringProbe() async {
    let store = FakeStore()
    let probe = FakeProbe(.success(F.session()), suspendUntilCancelled: true)
    let pipeline = F.pipeline(store, probe)
    let task = Task { await pipeline.add(.base(F.base)) }
    for _ in 0..<10_000 where probe.calls.isEmpty { await Task.yield() }
    #expect(probe.calls.count == 1)
    task.cancel()
    #expect(await task.value == .cancelled)
    #expect(store.addCalls.isEmpty)
  }

  @Test("switchToExisting switches and reports a duplicate")
  func switchToExisting() async {
    let a = F.saved(F.base), b = F.saved(F.other)
    let store = FakeStore(servers: [a, b], activeIndex: 0)
    let pipeline = F.pipeline(store, FakeProbe(.success(F.session())))
    #expect(await pipeline.switchToExisting(b.id) == .duplicate(b.id))
    #expect(store.switchCalls == [b.id])
    #expect(store.active?.id == b.id)
  }

  #if DEBUG
  @Test("debugMock with an unreachable probe still saves, recorded unreachable; a repeat switches")
  func debugMockUnreachable() async {
    let mock = URL(string: "http://127.0.0.1:8799")!
    let store = FakeStore()
    let probe = FakeProbe(.failure(.unreachable(.refused)))
    let pipeline = F.pipeline(store, probe)
    let first = await pipeline.add(.debugMock(mock))
    #expect(store.addCalls.count == 1)
    #expect(store.addCalls.first?.baseURL == mock)          // not normalised (http loopback kept)
    #expect(store.addCalls.first?.activate == true)
    #expect(store.addCalls.first?.handshake?.outcome == .known(.unreachable))
    let id = store.servers[0].id
    #expect(first == .added(id))
    #expect(store.active?.id == id)

    let other = F.saved(F.other)
    store.servers.append(other)
    store.active = other
    #expect(await pipeline.add(.debugMock(mock)) == .duplicate(id))
    #expect(store.switchCalls == [id])
    #expect(store.addCalls.count == 1)
    #expect(probe.calls == [mock])
  }

  @Test("debugMock with a compatible probe records the contract")
  func debugMockCompatible() async {
    let mock = URL(string: "http://127.0.0.1:8799")!
    let store = FakeStore()
    let result = await F.pipeline(store, FakeProbe(.success(F.session(minor: 2)))).add(.debugMock(mock))
    #expect(result == .added(store.servers[0].id))
    #expect(store.addCalls.first?.handshake?.outcome == .known(.compatible))
    #expect(store.addCalls.first?.handshake?.contract == ContractVersion(major: 1, minor: 2))
  }
  #endif
}
