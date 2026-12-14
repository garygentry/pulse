import Foundation
import PulseKit
import PulseMock
import Testing
@testable import NotificationsCore

/// One expectation row: what a contract fixture must interpret to.
struct PayloadExpectation: Sendable, CustomTestStringConvertible {
  let scenario: String
  let kind: InterpretedKind
  let severity: PushSeverity?
  let status: PushAlertStatus?
  let destination: TapDestination
  let fallbacks: Set<PayloadFallback>
  var testDescription: String { scenario }
}

@Suite("PayloadInterpreter over the contract fixtures")
struct PayloadFixtureTests {
  static let fp1 = TapDestination.alert(fingerprint: "0000000000000001")

  nonisolated static let rows: [PayloadExpectation] = [
    .init(scenario: "firing-critical", kind: .alert, severity: .critical, status: .firing, destination: fp1,
          fallbacks: []),
    .init(scenario: "firing-warning", kind: .alert, severity: .warning, status: .firing,
          destination: .alert(fingerprint: "0000000000000002"), fallbacks: []),
    .init(scenario: "firing-info", kind: .alert, severity: .info, status: .firing,
          destination: .alert(fingerprint: "0000000000000003"), fallbacks: []),
    .init(scenario: "firing-unknown-severity", kind: .alert, severity: .unknown, status: .firing,
          destination: .alert(fingerprint: "0000000000000004"), fallbacks: []),
    .init(scenario: "resolved", kind: .alert, severity: .critical, status: .resolved, destination: fp1,
          fallbacks: []),
    .init(scenario: "repeat", kind: .alert, severity: .critical, status: .firing, destination: fp1, fallbacks: []),
    .init(scenario: "no-badge", kind: .alert, severity: .warning, status: .firing,
          destination: .alert(fingerprint: "0000000000000002"), fallbacks: []),
    .init(scenario: "summary-mixed", kind: .summary, severity: nil, status: nil, destination: .alerts,
          fallbacks: []),
    .init(scenario: "summary-resolved-only", kind: .summary, severity: nil, status: nil, destination: .alerts,
          fallbacks: []),
    .init(scenario: "test", kind: .test, severity: nil, status: nil, destination: .home, fallbacks: []),
    .init(scenario: "truncated-max-length", kind: .alert, severity: .critical, status: .firing,
          destination: .alert(fingerprint: "0000000000000005"), fallbacks: []),
    .init(scenario: "unknown-field", kind: .alert, severity: .critical, status: .firing, destination: fp1,
          fallbacks: []),
    .init(scenario: "unknown-enum-push-alert-status", kind: .alert, severity: .critical, status: .firing,
          destination: fp1, fallbacks: [.status]),
    .init(scenario: "unknown-enum-push-severity", kind: .alert, severity: .unknown, status: .firing,
          destination: fp1, fallbacks: [.severity]),
    .init(scenario: "unknown-enum-push-kind", kind: .unknownKind, severity: nil, status: nil, destination: .home,
          fallbacks: [.kind]),
    .init(scenario: "unknown-enum-push-target-screen", kind: .alert, severity: .critical, status: .firing,
          destination: .home, fallbacks: [.targetScreen]),
    .init(scenario: "unknown-enum-push-category", kind: .alert, severity: .critical, status: .firing,
          destination: fp1, fallbacks: [.category]),
    .init(scenario: "unknown-enum-push-interruption-level", kind: .alert, severity: .critical, status: .firing,
          destination: fp1, fallbacks: [.interruptionLevel]),
    // Contract 1.2: `pulse.alert.name` and `.scope` are carried but do not change the interpretation.
    .init(scenario: "firing-scope-host", kind: .alert, severity: .critical, status: .firing,
          destination: .alert(fingerprint: "0000000000000006"), fallbacks: []),
    .init(scenario: "firing-scope-all-labels", kind: .alert, severity: .critical, status: .firing, destination: fp1,
          fallbacks: []),
    .init(scenario: "firing-scope-omitted-bounds", kind: .alert, severity: .warning, status: .firing,
          destination: .alert(fingerprint: "0000000000000007"), fallbacks: []),
  ]

  @Test("Every push-payload fixture decodes within the text bounds")
  func everyFixtureDecodes() throws {
    let entries = PayloadFixtures.allEntries()
    #expect(!entries.isEmpty)
    let catalog = try FixtureCatalog.locate()
    for entry in entries {
      let info = try PayloadFixtures.userInfo(data: catalog.data(for: entry), scenario: entry.scenario)
      let n = PayloadFixtures.interpret(info)
      #expect(n.kind != .undecodable, "\(entry.scenario)")
      #expect(n.formatVersion == 1, "\(entry.scenario)")
      #expect((n.title?.utf8.count ?? 0) <= PushLimits.titleBytes, "\(entry.scenario)")
      #expect((n.body?.utf8.count ?? 0) <= PushLimits.bodyBytes, "\(entry.scenario)")
    }
  }

  @Test("The expectation table covers every push-payload fixture exactly")
  func tableCoversEveryFixture() {
    let scenarios = Set(PayloadFixtures.allEntries().map(\.scenario))
    #expect(!scenarios.isEmpty)
    #expect(Set(Self.rows.map(\.scenario)) == scenarios)
    #expect(Self.rows.count == scenarios.count)
  }

  @Test("Each fixture matches its expected row", arguments: rows)
  func expectations(_ row: PayloadExpectation) throws {
    let n = try PayloadFixtures.interpret(row.scenario)
    #expect(n.kind == row.kind)
    #expect(n.severity == row.severity)
    #expect(n.status == row.status)
    #expect(n.destination == row.destination)
    #expect(n.fallbacks == row.fallbacks)
    #expect(n.decodeOutcome == (row.fallbacks.isEmpty ? .ok : .fallback))
    #expect(n.deliveredAt == PayloadFixtures.deliveredAt)
    #expect(n.title != nil)
  }

  @Test("no-badge has no badge; firing-critical keeps its badge and collapse id")
  func badgeAndCollapse() throws {
    #expect(try PayloadFixtures.interpret("no-badge").badge == nil)
    let critical = try PayloadFixtures.interpret("firing-critical")
    #expect(critical.badge == 3)
    #expect(critical.collapseId == "a-0000000000000001")
    #expect(try PayloadFixtures.interpret("test").collapseId == nil)
  }

  @Test("truncated-max-length keeps its 128-byte title and 512-byte body unchanged")
  func maxLengthUnchanged() throws {
    let info = try PayloadFixtures.userInfo("truncated-max-length")
    let aps = try #require(info["aps"] as? [String: Any])
    let alert = try #require(aps["alert"] as? [String: Any])
    let n = PayloadFixtures.interpret(info)
    #expect(n.title?.utf8.count == 128)
    #expect(n.body?.utf8.count == 512)
    #expect(n.title == alert["title"] as? String)
    #expect(n.body == alert["body"] as? String)
    #expect(!n.fallbacks.contains(.titleTruncated))
    #expect(!n.fallbacks.contains(.bodyTruncated))
  }

  @Test("unknown-enum-push-category has no registered category")
  func unknownCategory() throws {
    let info = try PayloadFixtures.userInfo("unknown-enum-push-category")
    let aps = try #require(info["aps"] as? [String: Any])
    let raw = try #require(aps["category"] as? String)
    #expect(NotificationCategoryID(OpenEnum<PushCategory>(rawValue: raw)) == nil)
  }
}
