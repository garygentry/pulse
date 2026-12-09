#if DEBUG
import ConnectionStore
import Foundation
import PulseKit
import PulseTestSupport
import Testing
@testable import Onboarding

/// The Debug-only `pair` entry point used by the Debug pair link.
@MainActor
@Suite("LinkParameterBroker debug pair entry", .timeLimit(.minutes(1)))
struct LinkParameterBrokerDebugTests {
  static let token = "AAAAAAAAAAAAAAAAAAAAAA"

  @Test("debugHandOffPair delivers to the pair claimant with the server and the value")
  func deliversToClaimant() {
    let broker = LinkParameterBroker(clock: TestClock(), onProgrammerError: { _ in })
    let recorder = ClaimRecorder()
    broker.claim("pair", handler: recorder.handler)
    let server = ServerID.make()
    broker.debugHandOffPair(Self.token, to: server)
    #expect(recorder.calls.count == 1)
    #expect(recorder.calls.first?.server == server)
    #expect(recorder.calls.first?.value == Self.token)
    #expect(broker.heldCount == 0)
  }

  @Test("With no claimant yet the value waits for a late claim, then is delivered once")
  func parksUntilClaimed() {
    let broker = LinkParameterBroker(clock: TestClock(), onProgrammerError: { _ in })
    let server = ServerID.make()
    broker.debugHandOffPair(Self.token, to: server)
    #expect(broker.awaitingNames == ["pair"])
    let recorder = ClaimRecorder()
    broker.claim("pair", handler: recorder.handler)
    #expect(recorder.calls.count == 1)
    #expect(recorder.calls.first?.server == server)
    #expect(broker.awaitingNames.isEmpty)
  }
}
#endif
