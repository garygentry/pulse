import Foundation
import Testing
@testable import PulseKit
import PulseMock

/// Decodes the committed contract fixtures with the wire models.
@Suite("Wire models decode contract fixtures", .tags(.fixtures))
struct WireModelFixtureTests {
  /// Push operations are deliberately unmodelled in this client.
  static let decodable: [FixtureEntry] = {
    (try? ContractFixtures.entries())?.filter {
      ["response", "error", "event", "handshake"].contains($0.kind.rawValue) && !$0.operation.contains("push")
    } ?? []
  }()

  /// Decodes one entry with the model its operation and kind call for; returns the model's type name.
  static func decode(_ entry: FixtureEntry) throws -> String {
    let data = try ContractFixtures.data(entry.path)
    let decoder = JSONDecoder()
    switch entry.kind.rawValue {
    case "error":
      if let code = try? decoder.decode(CodeProbe.self, from: data).code, code.hasPrefix(bundleErrorCodePrefix) {
        _ = try decoder.decode(BundleErrorBody.self, from: data)
        return "BundleErrorBody"
      }
      _ = try decoder.decode(ErrorEnvelope.self, from: data)
      return "ErrorEnvelope"
    case "event":
      _ = try decoder.decode(LiveTick.self, from: data)
      return "LiveTick"
    case "handshake":
      _ = try decoder.decode(HandshakeFixture.self, from: data)
      return "SessionPayload"
    default:
      switch entry.operation {
      case "GET /api/session": _ = try decoder.decode(SessionPayload.self, from: data); return "SessionPayload"
      case "GET /api/overview": _ = try decoder.decode(OverviewSnapshotV2.self, from: data); return "OverviewSnapshotV2"
      case "GET /api/alerts": _ = try decoder.decode(AlertsPayload.self, from: data); return "AlertsPayload"
      case "GET /api/estate": _ = try decoder.decode(EstatePayload.self, from: data); return "EstatePayload"
      case "GET /api/timeline": _ = try decoder.decode(TimelinePayload.self, from: data); return "TimelinePayload"
      case "GET /api/history/estate/:queryId", "GET /api/history/target/:drilldownId/:queryId":
        _ = try decoder.decode(HistoryPayload.self, from: data); return "HistoryPayload"
      case "GET /api/history/alerts":
        _ = try decoder.decode(IntervalHistoryPayload.self, from: data); return "IntervalHistoryPayload"
      case "GET /api/history/checks/:endpoint":
        _ = try decoder.decode(EndpointHistoryPayload.self, from: data); return "EndpointHistoryPayload"
      case "POST /api/mutations/acks":
        _ = try decoder.decode(MutationSuccess<SetAckResult>.self, from: data); return "MutationSuccess"
      case "POST /api/mutations/acks/remove":
        _ = try decoder.decode(MutationSuccess<RemoveAckResult>.self, from: data); return "MutationSuccess"
      case "POST /api/mutations/silences":
        _ = try decoder.decode(MutationSuccess<CreateSilenceResult>.self, from: data); return "MutationSuccess"
      case "POST /api/mutations/silences/expire":
        _ = try decoder.decode(MutationSuccess<ExpireSilenceResult>.self, from: data); return "MutationSuccess"
      default:
        throw UnmodelledOperation(operation: entry.operation)
      }
    }
  }

  struct CodeProbe: Decodable { let code: String }
  struct HandshakeFixture: Decodable { let session: SessionPayload }
  struct UnmodelledOperation: Error { let operation: String }

  @Test("The contract index is readable and has modelled fixtures")
  func indexIsReadable() throws {
    #expect(try !ContractFixtures.entries().isEmpty)
    #expect(!Self.decodable.isEmpty)
  }

  @Test("Every modelled response, error, event and handshake fixture decodes", arguments: decodable)
  func fixtureDecodes(_ entry: FixtureEntry) throws {
    _ = try Self.decode(entry)
  }

  @Test("Every top-level model decodes at least one fixture")
  func everyModelIsCovered() throws {
    let covered = Set(try Self.decodable.map(Self.decode))
    let expected: Set<String> = [
      "SessionPayload", "OverviewSnapshotV2", "AlertsPayload", "EstatePayload", "TimelinePayload", "HistoryPayload",
      "IntervalHistoryPayload", "EndpointHistoryPayload", "ErrorEnvelope", "BundleErrorBody", "LiveTick",
      "MutationSuccess",
    ]
    #expect(covered == expected)
  }

  // MARK: Session

  @Test("Session typical decodes its contract and identity")
  func sessionTypical() throws {
    let s = try ContractFixtures.decode(SessionPayload.self, "fixtures/session/typical.json")
    #expect(s.authMode == .known(.proxyHeader))
    #expect(s.contract == SessionContract(major: 1, minor: 2, capabilities: []))
    #expect(s.device == nil)
    #expect(s.identity?.source == "proxy-header")
    #expect(s.capabilities.ack)
  }

  @Test("A session without a contract decodes with a nil contract")
  func sessionWithoutContract() throws {
    struct Fixture: Decodable { let session: SessionPayload }
    let f = try ContractFixtures.decode(Fixture.self, "fixtures/handshake/server-too-old-absent.json")
    #expect(f.session.contract == nil)
  }

  @Test("An unknown auth mode keeps its raw value")
  func sessionUnknownAuthMode() throws {
    let s = try ContractFixtures.decode(SessionPayload.self, "fixtures/session/unknown-enum-auth-mode.json")
    #expect(s.authMode == .unknown("future-value"))
  }

  // MARK: Overview

  @Test("Overview typical decodes hosts, signals and sections")
  func overviewTypical() throws {
    let o = try ContractFixtures.decode(OverviewSnapshotV2.self, "fixtures/overview/typical.json")
    #expect(!o.hosts.isEmpty)
    #expect(o.alertCounts.firing >= 0)
    _ = o.coverage.availability.state
  }

  @Test("An unknown target status resolves to unknown")
  func overviewUnknownTargetStatus() throws {
    let o = try ContractFixtures.decode(OverviewSnapshotV2.self, "fixtures/overview/unknown-enum-target-status.json")
    let host = try #require(o.hosts.first { $0.rollup == .unknown("future-value") })
    #expect(host.rollup.resolved == .unknown)
  }

  @Test("Overview tolerates unknown fields")
  func overviewUnknownFields() throws {
    _ = try ContractFixtures.decode(OverviewSnapshotV2.self, "fixtures/overview/unknown-fields.json")
  }

  // MARK: Alerts

  @Test("Alerts typical decodes alerts, rules and silences")
  func alertsTypical() throws {
    let a = try ContractFixtures.decode(AlertsPayload.self, "fixtures/alerts/typical.json")
    #expect(!a.alerts.isEmpty)
  }

  @Test("An unknown alert state resolves to firing")
  func alertsUnknownState() throws {
    let a = try ContractFixtures.decode(AlertsPayload.self, "fixtures/alerts/unknown-enum-alert-state.json")
    let alert = try #require(a.alerts.first { $0.state == .unknown("future-value") })
    #expect(alert.state.resolved == .firing)
  }

  @Test("An unknown target kind keeps its raw value")
  func alertsUnknownTargetKind() throws {
    let a = try ContractFixtures.decode(AlertsPayload.self, "fixtures/alerts/unknown-enum-target-kind.json")
    #expect(a.alerts.contains { $0.historyRef?.target?.kind == .unknown("future-value") })
  }

  // MARK: Estate

  @Test("Estate typical decodes each host class's detail")
  func estateTypical() throws {
    let e = try ContractFixtures.decode(EstatePayload.self, "fixtures/estate/typical.json")
    var seen: Set<String> = []
    for host in e.estate.hosts {
      switch host.detail {
      case .excluded: seen.insert("excluded")
      case .hypervisorAPI: seen.insert("hypervisor-api")
      case .managedLinux: seen.insert("managed-linux")
      case .nasAPI(let endpoint, let credential):
        seen.insert("nas-api")
        #expect(endpoint == nil && credential == nil)
      case .probeOnly(let probe):
        seen.insert("probe-only")
        #expect(probe.expect == nil)
      case .unknown: Issue.record("unexpected unknown detail on \(host.name)")
      }
    }
    #expect(seen == ["excluded", "hypervisor-api", "managed-linux", "nas-api", "probe-only"])
  }

  @Test("Estate hosts round-trip through encoding")
  func estateHostRoundTrip() throws {
    let e = try ContractFixtures.decode(EstatePayload.self, "fixtures/estate/all-optional.json")
    let again = try JSONDecoder().decode([EstateHost].self, from: JSONEncoder().encode(e.estate.hosts))
    #expect(again == e.estate.hosts)
  }

  @Test("A host with an unknown collection class keeps no detail")
  func estateUnknownCollectionClass() throws {
    let data = try ContractFixtures.data("fixtures/estate/typical.json")
    var root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    var estate = try #require(root["estate"] as? [String: Any])
    var hosts = try #require(estate["hosts"] as? [[String: Any]])
    hosts[0]["collectionClass"] = "future-value"
    hosts[0]["detail"] = ["anything": [1, 2, 3]]
    estate["hosts"] = hosts
    root["estate"] = estate
    let e = try JSONDecoder().decode(EstatePayload.self, from: JSONSerialization.data(withJSONObject: root))
    #expect(e.estate.hosts[0].collectionClass == .unknown("future-value"))
    #expect(e.estate.hosts[0].detail == .unknown)
  }

  @Test("An unknown coverage collection class keeps its raw value")
  func estateUnknownCoverageClass() throws {
    let e = try ContractFixtures.decode(EstatePayload.self, "fixtures/estate/unknown-enum-collection-class.json")
    let all = (e.coverage.value?.covered ?? []) + (e.coverage.value?.gaps ?? []) + (e.coverage.value?.suppressed ?? [])
    #expect(all.contains { $0.collectionClass == .unknown("future-value") })
  }

  // MARK: Timeline

  @Test("Timeline typical decodes targets and ranges")
  func timelineTypical() throws {
    let t = try ContractFixtures.decode(TimelinePayload.self, "fixtures/timeline/typical.json")
    #expect(!t.targets.isEmpty)
    #expect(!t.alertHistory.ranges.isEmpty)
  }

  // MARK: History

  @Test("Estate history decodes points, including null values")
  func historyEstateTypical() throws {
    let h = try ContractFixtures.decode(HistoryPayload.self, "fixtures/history-estate/typical.json")
    let points = h.series.flatMap(\.points)
    #expect(!points.isEmpty)
    #expect(points.contains { $0.v == nil })
  }

  @Test("Target history decodes")
  func historyTargetTypical() throws {
    _ = try ContractFixtures.decode(HistoryPayload.self, "fixtures/history-target/typical.json")
  }

  @Test("Alert interval history decodes lanes")
  func historyAlertsTypical() throws {
    let h = try ContractFixtures.decode(IntervalHistoryPayload.self, "fixtures/history-alerts/typical.json")
    #expect(!h.lanes.isEmpty)
  }

  @Test("Endpoint history decodes results")
  func historyChecksTypical() throws {
    let h = try ContractFixtures.decode(EndpointHistoryPayload.self, "fixtures/history-checks/typical.json")
    #expect(!h.results.isEmpty)
  }

  @Test("A history point that is not a pair fails to decode")
  func historyPointShape() throws {
    #expect(throws: DecodingError.self) { try JSONDecoder().decode(HistoryPoint.self, from: Data("[1, 2, 3]".utf8)) }
    let p = try JSONDecoder().decode(HistoryPoint.self, from: Data("[1.5, null]".utf8))
    #expect(p == HistoryPoint(t: 1.5, v: nil))
    #expect(try JSONDecoder().decode(HistoryPoint.self, from: JSONEncoder().encode(p)) == p)
  }

  // MARK: Errors

  @Test("An error envelope decodes its code")
  func errorEnvelope() throws {
    let e = try ContractFixtures.decode(ErrorEnvelope.self, "fixtures/errors/invalid-request.json")
    #expect(e.code == .known(.invalidRequest))
  }

  @Test("An unknown error code keeps its raw value")
  func errorUnknownCode() throws {
    let e = try ContractFixtures.decode(ErrorEnvelope.self, "fixtures/errors/unknown-enum-api-error-code.json")
    #expect(e.code == .unknown("future-value"))
  }

  @Test("A bundle error body decodes its kind and path")
  func bundleError() throws {
    let b = try ContractFixtures.decode(BundleErrorBody.self, "fixtures/errors/bundle-error-missing.json")
    #expect(b.code.hasPrefix(bundleErrorCodePrefix))
    #expect(b.kind == .known(.missing))
    #expect(!b.path.isEmpty)
  }

  // MARK: Live

  @Test("A tick decodes identities for every modelled view")
  func liveTick() throws {
    let t = try ContractFixtures.decode(LiveTick.self, "fixtures/events/tick-typical.json")
    for view in ViewKind.allCases { #expect(t.identity(of: view) != nil) }
    #expect(t.identities["engine"] != nil)
  }

  @Test("A tick with an unknown view keeps it and ignores it")
  func liveTickUnknownView() throws {
    let t = try ContractFixtures.decode(LiveTick.self, "fixtures/events/tick-unknown-view.json")
    #expect(t.identities["future-view"] != nil)
    #expect(ViewKind(rawValue: "future-view") == nil)
  }
}
