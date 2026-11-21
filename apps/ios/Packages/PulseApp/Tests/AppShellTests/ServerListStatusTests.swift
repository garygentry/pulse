import ConnectionStore
import Foundation
import PulseKit
import Testing
@testable import AppShell

@Suite("Server-list row status")
struct ServerListStatusTests {
  static let activeID = ServerID("11111111-2222-3333-4444-555555555555")!
  static let otherID = ServerID("66666666-7777-8888-9999-AAAAAAAAAAAA")!
  static let checkedAt = Date(timeIntervalSince1970: 1_795_132_800)

  static func server(_ id: ServerID, outcome: HandshakeRecord.Outcome?) -> SavedServer {
    SavedServer(
      id: id, baseURL: URL(string: "https://pulse.example.com")!, nickname: "pulse.example.com",
      lastHandshake: outcome.map {
        HandshakeRecord(outcome: .known($0), contract: ContractVersion(major: 1, minor: 1), capabilities: [],
                        at: checkedAt)
      })
  }

  @Test func activeServerWithStateShowsItsState() {
    let server = Self.server(Self.activeID, outcome: .compatible)
    let state = ConnectionState.stale(lastHeard: Self.checkedAt)
    let p = ServerListStatus.presentation(for: server, activeID: Self.activeID, activeState: state)
    #expect(p == state.presentation)
  }

  @Test func activeServerWithoutStateFallsBackToItsRecord() {
    let server = Self.server(Self.activeID, outcome: .unreachable)
    let p = ServerListStatus.presentation(for: server, activeID: Self.activeID, activeState: nil)
    #expect(p == server.lastHandshake!.presentation)
    #expect(p.tone == .danger)
  }

  @Test func activeServerWithoutStateOrRecordIsNeverChecked() {
    let server = Self.server(Self.activeID, outcome: nil)
    let p = ServerListStatus.presentation(for: server, activeID: Self.activeID, activeState: nil)
    #expect(p == HandshakeRecord.neverCheckedPresentation)
  }

  @Test func nonActiveServerShowsItsRecordNotTheActiveState() {
    let server = Self.server(Self.otherID, outcome: .compatible)
    let p = ServerListStatus.presentation(for: server, activeID: Self.activeID, activeState: .unreachable)
    #expect(p == server.lastHandshake!.presentation)
    #expect(ConnectionStatePresentationTests.english(p.label) == "Compatible")
  }

  @Test func nonActiveServerNeverCheckedShowsNotCheckedYet() {
    let server = Self.server(Self.otherID, outcome: nil)
    let p = ServerListStatus.presentation(for: server, activeID: Self.activeID, activeState: .live(lastHeard: .now))
    #expect(p == HandshakeRecord.neverCheckedPresentation)
  }

  @Test func noActiveServerShowsTheRecord() {
    let server = Self.server(Self.otherID, outcome: .clientTooOld)
    let p = ServerListStatus.presentation(for: server, activeID: nil, activeState: nil)
    #expect(p == server.lastHandshake!.presentation)
  }

  /// A server whose last handshake answered NOT_READY reads as pending "Server starting", never unhealthy.
  @Test func serverStartingOutcomePresentsAsPendingServerStarting() {
    let server = Self.server(Self.otherID, outcome: .serverStarting)
    let p = ServerListStatus.presentation(for: server, activeID: Self.activeID, activeState: .live(lastHeard: .now))
    #expect(p.tone == .pending)
    #expect(p.symbol == "hourglass")
    #expect(ConnectionStatePresentationTests.english(p.label) == "Server starting")
    #expect(p != HandshakeRecord(outcome: .known(.serverUnhealthy), contract: nil, capabilities: [],
                                 at: Self.checkedAt).presentation)
  }
}
