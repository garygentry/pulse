import Foundation
import MonitoringCore
import PulseKit
import Testing
@testable import Monitoring

@MainActor
@Suite("Target detail presentation")
struct TargetDetailPresentationTests {
  struct Inputs {
    let overview: OverviewSnapshotV2
    let estate: EstatePayload
    let timeline: TimelinePayload
  }

  static func inputs() throws -> Inputs {
    Inputs(overview: try TestPayloads.overview(), estate: try TestPayloads.estate(),
           timeline: try TestPayloads.timeline())
  }

  static func hostKey(_ overview: OverviewSnapshotV2) throws -> TargetKey {
    let host = try #require(overview.hosts.first { !$0.services.isEmpty })
    return TargetKey(kind: .host, id: host.drilldownId)
  }

  static func serviceKey(_ overview: OverviewSnapshotV2) throws -> TargetKey {
    let host = try #require(overview.hosts.first { !$0.services.isEmpty })
    let service = try #require(host.services.first)
    return TargetKey(kind: .service, id: service.drilldownId)
  }

  static func model(_ state: TargetDetailState) throws -> TargetDetailModel {
    guard case .content(let model, _) = state else {
      Issue.record("expected content, got \(state)")
      throw CancellationError()
    }
    return model
  }

  @Test("A host shows services and no host link")
  func hostSections() throws {
    let inputs = try Self.inputs()
    let key = try Self.hostKey(inputs.overview)
    let state = TargetDetailContent.state(key: key, overview: inputs.overview, estate: inputs.estate,
                                          timeline: inputs.timeline, memory: nil)
    let model = try Self.model(state)
    let layout = TargetDetailContent.layout(key: key, model: model)
    #expect(layout.sections.contains(.services))
    #expect(!layout.showsHostLink)
    #expect(Array(layout.sections.prefix(6)) == [.status, .signals, .alerts, .checks, .facts, .artifacts])
    let title = TargetDetailContent.title(state, key: key, overview: inputs.overview, estate: inputs.estate)
    let name = try #require(inputs.overview.hosts.first { $0.drilldownId == key.id }?.name)
    #expect(title == name)
  }

  @Test("A service shows its host link and no services section")
  func serviceSections() throws {
    let inputs = try Self.inputs()
    let key = try Self.serviceKey(inputs.overview)
    let state = TargetDetailContent.state(key: key, overview: inputs.overview, estate: inputs.estate,
                                          timeline: inputs.timeline, memory: nil)
    let model = try Self.model(state)
    let layout = TargetDetailContent.layout(key: key, model: model)
    #expect(!layout.sections.contains(.services))
    #expect(layout.showsHostLink)
    #expect(model.parent == (try Self.hostKey(inputs.overview)))
  }

  @Test("Charts and links sections follow the model")
  func optionalSections() throws {
    let inputs = try Self.inputs()
    let key = try Self.hostKey(inputs.overview)
    let withoutIndex = TargetDetailContent.state(key: key, overview: inputs.overview, estate: inputs.estate,
                                                 timeline: nil, memory: nil)
    let layout = TargetDetailContent.layout(key: key, model: try Self.model(withoutIndex))
    #expect(!layout.sections.contains(.charts))
  }

  @Test("Overview without estate is loading, never not in estate")
  func loadingUntilBoth() throws {
    let inputs = try Self.inputs()
    let absent = TargetKey(kind: .host, id: "host:absent01")
    let present = try Self.hostKey(inputs.overview)
    for key in [absent, present] {
      #expect(TargetDetailContent.state(key: key, overview: inputs.overview, estate: nil, timeline: inputs.timeline,
                                        memory: nil) == .loading)
      #expect(TargetDetailContent.state(key: key, overview: nil, estate: inputs.estate, timeline: inputs.timeline,
                                        memory: nil) == .loading)
    }
  }

  @Test("An unknown target with nothing remembered is the absent state")
  func absentState() throws {
    let inputs = try Self.inputs()
    let key = TargetKey(kind: .host, id: "host:absent01")
    let state = TargetDetailContent.state(key: key, overview: inputs.overview, estate: inputs.estate,
                                          timeline: inputs.timeline, memory: nil)
    #expect(state == .absent)
  }

  @Test("A remembered target that left current data keeps its last-seen content")
  func lastSeenState() throws {
    let inputs = try Self.inputs()
    let key = TargetKey(kind: .host, id: "host:absent01")
    let memory = TargetFacts(key: key, name: "gone01", overviewHost: nil, overviewService: nil, estateHost: nil,
                             estateService: nil)
    let state = TargetDetailContent.state(key: key, overview: inputs.overview, estate: inputs.estate,
                                          timeline: inputs.timeline, memory: memory)
    guard case .content(_, let lastSeen) = state else {
      Issue.record("expected last-seen content, got \(state)")
      return
    }
    #expect(lastSeen == memory)
    let title = TargetDetailContent.title(state, key: key, overview: inputs.overview, estate: inputs.estate)
    #expect(title == "gone01")
  }

  @Test("A check owned by another service is navigable; one owned by this target is not")
  func checkDestinations() {
    let key = TargetKey(kind: .service, id: "svc:web01/app")
    let other = TargetKey(kind: .service, id: "svc:web01/db")
    func row(_ owner: TargetKey?) -> CheckRow {
      CheckRow(endpoint: "web01-app", success: true, observedAt: nil, durationMs: 12, owner: owner)
    }
    #expect(TargetDetailContent.checkDestination(row(other), key: key) == other)
    #expect(TargetDetailContent.checkDestination(row(key), key: key) == nil)
    #expect(TargetDetailContent.checkDestination(row(nil), key: key) == nil)
    #expect(TargetDetailContent.checkDestination(row(TargetKey(kind: .host, id: "host:web01")), key: key) == nil)
  }

  @Test("Show in Alerts opens Firing filtered by the target's host/service value")
  func showInAlertsParams() {
    let key = TargetKey(kind: .host, id: "host:web01")
    let params = TargetDetailContent.showInAlertsParams(key)
    #expect(params["tab"] == "firing")
    #expect(params["hs"] == "host:web01")
    #expect(params["target"] == nil)
  }

  @Test("Last-seen headers carry the suffix")
  func lastSeenHeader() {
    let plain = String(localized: TargetDetailContent.header(.signals, isLastSeen: false))
    let remembered = String(localized: TargetDetailContent.header(.signals, isLastSeen: true))
    #expect(plain == "Live signals")
    #expect(remembered == "Live signals (last seen)")
  }
}
