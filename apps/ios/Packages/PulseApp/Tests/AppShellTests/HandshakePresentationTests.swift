import ConnectionStore
import Foundation
import PulseKit
import Testing
@testable import AppShell

@Suite("Handshake-record presentation")
struct HandshakePresentationTests {
  struct Row: Sendable, CustomTestStringConvertible {
    let outcome: OpenEnum<HandshakeRecord.Outcome>
    let tone: Tone
    let symbol: String
    let label: String
    let labelKey: String
    var testDescription: String { outcome.rawValue }
  }

  static let rows: [Row] = [
    Row(outcome: .known(.compatible), tone: .ok, symbol: "checkmark.circle", label: "Compatible",
        labelKey: "handshake.compatible"),
    Row(outcome: .known(.serverTooOld), tone: .neutral, symbol: "arrow.up.circle",
        label: "Incompatible: update server", labelKey: "handshake.serverTooOld"),
    Row(outcome: .known(.clientTooOld), tone: .neutral, symbol: "arrow.up.circle",
        label: "Incompatible: update app", labelKey: "handshake.clientTooOld"),
    Row(outcome: .known(.unreachable), tone: .danger, symbol: "xmark.circle", label: "Unreachable",
        labelKey: "handshake.unreachable"),
    Row(outcome: .known(.certificateNotTrusted), tone: .danger, symbol: "exclamationmark.octagon",
        label: "Certificate not trusted", labelKey: "handshake.certificateNotTrusted"),
    Row(outcome: .known(.nonPulse), tone: .danger, symbol: "exclamationmark.triangle",
        label: "Not a Pulse server response", labelKey: "handshake.nonPulse"),
    Row(outcome: .known(.serverStarting), tone: .pending, symbol: "hourglass", label: "Server starting",
        labelKey: "handshake.serverStarting"),
    Row(outcome: .known(.serverUnhealthy), tone: .danger, symbol: "exclamationmark.triangle",
        label: "Server unhealthy", labelKey: "handshake.serverUnhealthy"),
    Row(outcome: .unknown("future"), tone: .danger, symbol: "exclamationmark.triangle",
        label: "Server unhealthy", labelKey: "handshake.serverUnhealthy"),
  ]

  static func record(_ outcome: OpenEnum<HandshakeRecord.Outcome>) -> HandshakeRecord {
    HandshakeRecord(outcome: outcome, contract: ContractVersion(major: 1, minor: 1), capabilities: [],
                    at: Date(timeIntervalSince1970: 1_795_132_800))
  }

  /// Fails to compile when `Outcome` gains a case, so `rows` must be revisited.
  @Test func everyOutcomeHasARow() {
    for outcome in HandshakeRecord.Outcome.allCases {
      switch outcome {
      case .compatible, .serverTooOld, .clientTooOld, .unreachable, .certificateNotTrusted, .nonPulse,
           .serverUnhealthy, .serverStarting:
        #expect(Self.rows.contains { $0.outcome == .known(outcome) })
      }
    }
  }

  @Test(arguments: rows)
  func presentation(_ row: Row) {
    let p = Self.record(row.outcome).presentation
    #expect(p.tone == row.tone)
    #expect(p.symbol == row.symbol)
    #expect(p.variant == .soft)
    #expect(p.label.key == row.labelKey)
    #expect(ConnectionStatePresentationTests.english(p.label) == row.label)
  }

  @Test func serverStartingIsPendingNeverDanger() {
    let p = Self.record(.known(.serverStarting)).presentation
    #expect(p.tone == .pending)
    #expect(p.tone != .danger)
    #expect(ConnectionStatePresentationTests.english(p.label) == "Server starting")
    // It reads the same as the chrome's starting state.
    let chrome = ConnectionState.loading(serverStarting: true).presentation
    #expect(p.tone == chrome.tone)
    #expect(p.symbol == chrome.symbol)
  }

  @Test func unknownOutcomeEqualsServerUnhealthy() {
    #expect(Self.record(.unknown("future")).presentation == Self.record(.known(.serverUnhealthy)).presentation)
  }

  @Test func neverChecked() {
    let p = HandshakeRecord.neverCheckedPresentation
    #expect(p.tone == .neutral)
    #expect(p.symbol == "questionmark.circle")
    #expect(p.label.key == "handshake.neverChecked")
    #expect(ConnectionStatePresentationTests.english(p.label) == "Not checked yet")
  }
}
