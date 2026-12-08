import Foundation
import PulseKit
import Testing
@testable import NotificationsCore

@Suite("PayloadSnapshot")
struct PayloadSnapshotTests {
  /// Every interpreted notification the fixture and hand-built tables produce.
  static func corpus() throws -> [InterpretedNotification] {
    var out = try PayloadFixtureTests.rows.map { try PayloadFixtures.interpret($0.scenario) }
    out += PayloadMalformedTests.undecodableInputs.map { PayloadFixtures.interpret($0.userInfo) }
    out += PayloadDestinationTests.cases.map {
      PayloadFixtures.interpret(PayloadFixtures.payload(kind: $0.kind, title: $0.title, screen: $0.screen,
                                                        targetFingerprint: $0.fingerprint,
                                                        alertFingerprint: $0.fingerprint ?? "bad"))
    }
    out += PayloadFingerprintTests.cases.flatMap { c in
      ["T", ""].map {
        PayloadFixtures.interpret(PayloadFixtures.payload(title: $0, targetFingerprint: c.value,
                                                          alertFingerprint: c.value, includeAlert: c.value != nil))
      }
    }
    out.append(PayloadFixtures.interpret(PayloadFixtures.payload(includeAlert: false)))
    return out
  }

  @Test("snapshot != nil iff title != nil, and invalidAlert(hasSnapshot:) agrees")
  func invariant() throws {
    let corpus = try Self.corpus()
    #expect(corpus.count > 40)
    var sawInvalidTrue = false, sawInvalidFalse = false
    for n in corpus {
      let snapshot = PayloadSnapshot(n)
      #expect((snapshot != nil) == (n.title != nil))
      if case .invalidAlert(let hasSnapshot) = n.destination {
        #expect(hasSnapshot == (snapshot != nil))
        if hasSnapshot { sawInvalidTrue = true } else { sawInvalidFalse = true }
      }
      if let snapshot {
        if case .alert(let fp) = n.destination { #expect(snapshot.fingerprint == fp) } else {
          #expect(snapshot.fingerprint == nil)
        }
        #expect(snapshot.receivedAt == n.deliveredAt)
      }
    }
    #expect(sawInvalidTrue && sawInvalidFalse)
  }

  @Test("Alert fields carry over")
  func alertFields() throws {
    let s = try #require(PayloadSnapshot(try PayloadFixtures.interpret("resolved")))
    #expect(!s.title.isEmpty)
    #expect(s.severity == .critical)
    #expect(s.status == .resolved)
    #expect(s.fingerprint == "0000000000000001")
    #expect(s.receivedAt == PayloadFixtures.deliveredAt)
  }

  @Test("Non-alert kinds fall back to unknown/firing")
  func fallbacks() throws {
    let s = try #require(PayloadSnapshot(try PayloadFixtures.interpret("summary-mixed")))
    #expect(s.severity == .unknown)
    #expect(s.status == .firing)
    #expect(s.fingerprint == nil)
  }

  @Test("A nil body becomes empty")
  func nilBody() {
    let n = InterpretedNotification(kind: .alert, title: "T", body: nil, severity: nil, status: nil,
                                    destination: .home, badge: nil, deliveredAt: PayloadFixtures.deliveredAt,
                                    collapseId: nil, formatVersion: 1, fallbacks: [])
    #expect(PayloadSnapshot(n)?.body == "")
  }
}
