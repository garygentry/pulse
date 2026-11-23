import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("TargetDetailModel")
struct TargetDetailModelTests {
  static let web01 = TargetKey(kind: .host, id: "host:web01")
  static let nginx = TargetKey(kind: .service, id: "svc:web01/nginx")

  static func overview(_ hosts: [HostStatus], signals: [LiveSignal] = []) -> OverviewSnapshotV2 {
    DetailBuilders.withSignals(OverviewBuilders.snapshot(hosts: hosts), signals)
  }

  @Test("Present host from the typical fixtures")
  func presentHost() throws {
    let overview = try OverviewBuilders.fixture("typical")
    let estate = try EstateBuilders.fixture("typical")
    let timeline = try TimelineBuilders.fixture(.timeline, "typical", as: TimelinePayload.self)
    let host = overview.hosts[0]
    let key = TargetKey(kind: .host, id: host.drilldownId)
    let model = TargetDetailModel.build(key: key, overview: overview, estate: estate, timeline: timeline, memory: nil)
    #expect(model.presence == .present)
    #expect(model.status == EffectiveStatus.of(host.rollupEvidence))
    #expect(model.evidence == PartState(host.rollupEvidence.availability))
    #expect(model.alerts == host.activeAlerts)
    #expect(model.facts == nil)
    #expect(model.parent == nil)
    let overviewChildren = host.services.map { TargetKey(kind: .service, id: $0.drilldownId) }
    #expect(Array(model.children.prefix(overviewChildren.count)) == overviewChildren)
    #expect(model.charts == ChartSpecs.forTarget(key, timeline: timeline))
    #expect(!model.charts.isEmpty)
    let grafana = try #require(model.links.first { $0.kind == .grafana })
    #expect(grafana.url?.absoluteString == host.grafana?.url)
    let expectedSignals = overview.signals.filter { $0.target.id == key.id && $0.target.kind.known == .host }.map(\.id)
    let signalIDs = model.signals.map(\.id)
    #expect(signalIDs == expectedSignals)
  }

  @Test("Present service: status from its evidence, parent from the overview host")
  func presentService() throws {
    let overview = try OverviewBuilders.fixture("typical")
    let host = overview.hosts[0]
    let service = host.services[0]
    let key = TargetKey(kind: .service, id: service.drilldownId)
    let model = TargetDetailModel.build(key: key, overview: overview, estate: nil, timeline: nil, memory: nil)
    #expect(model.presence == .present)
    #expect(model.status == EffectiveStatus.of(service.statusEvidence))
    #expect(model.parent == TargetKey(kind: .host, id: host.drilldownId))
    #expect(model.children.isEmpty)
    #expect(model.charts.isEmpty)
  }

  @Test("Not in the estate with memory keeps the last-seen sections")
  func notInEstateWithMemory() throws {
    let checks = [DetailBuilders.check("web01/http")]
    let alerts = [OverviewBuilders.alert("a1")]
    let seen = DetailBuilders.host(OverviewBuilders.host("web01", status: "critical"), alerts: alerts, checks: checks,
                                   services: [OverviewBuilders.service("svc:web01/nginx")])
    let memory = try #require(TargetFacts.capture(Self.web01, overview: Self.overview([seen]), estate: nil))
    let model = TargetDetailModel.build(key: Self.web01, overview: Self.overview([]), estate: nil, timeline: nil,
                                        memory: memory)
    #expect(model.presence == .notInEstate(lastSeen: memory))
    #expect(model.facts == memory)
    #expect(model.status == .critical)
    #expect(model.alerts == alerts)
    #expect(model.checks.map(\.endpoint) == ["web01/http"])
    #expect(model.children == [Self.nginx])
  }

  @Test("A link with nothing known: empty sections, status unknown")
  func nothingKnown() throws {
    let overview = try OverviewBuilders.fixture("typical")
    let timeline = try TimelineBuilders.fixture(.timeline, "typical", as: TimelinePayload.self)
    let key = TargetKey(kind: .host, id: "host:absent01")
    let model = TargetDetailModel.build(key: key, overview: overview, estate: try EstateBuilders.fixture("typical"),
                                        timeline: timeline, memory: nil)
    #expect(model.presence == .notInEstate(lastSeen: nil))
    #expect(model.status == .unknown)
    #expect(model.evidence == .unavailable(lastGoodAt: nil, message: nil))
    #expect(model.signals.isEmpty && model.alerts.isEmpty && model.checks.isEmpty)
    #expect(model.charts.isEmpty && model.links.isEmpty && model.children.isEmpty)
    #expect(model.parent == nil && model.suppression == nil && model.live == nil && model.facts == nil)
  }

  @Test("A memory for another key is ignored")
  func mismatchedMemory() throws {
    let memory = try #require(TargetFacts.capture(Self.web01, overview: Self.overview([OverviewBuilders.host("web01")]),
                                                  estate: nil))
    let key = TargetKey(kind: .host, id: "host:db01")
    let model = TargetDetailModel.build(key: key, overview: nil, estate: nil, timeline: nil, memory: memory)
    #expect(model.presence == .notInEstate(lastSeen: nil))
  }

  @Test("An estate-only target is present with status unknown")
  func estateOnly() throws {
    let suppression = EstateSuppression(class: .known(.excluded), rationale: "planned")
    let estate = try DetailBuilders.estate(hosts: [DetailBuilders.estateHost("web01", suppressed: suppression)],
                                           services: [DetailBuilders.estateService("svc:web01/nginx", host: "web01")])
    let model = TargetDetailModel.build(key: Self.web01, overview: Self.overview([]), estate: estate, timeline: nil,
                                        memory: nil)
    #expect(model.presence == .present)
    #expect(model.status == .unknown)
    #expect(model.live == nil)
    #expect(model.suppression == OverviewSuppression(class: "excluded", rationale: "planned"))
    #expect(model.children == [Self.nginx])
  }

  @Test("A stale signal keeps its value; unavailable, not configured, null and non-finite are nil")
  func signalValues() {
    let ref = TargetRef(id: "host:web01", kind: .known(.host))
    let signals = [
      DetailBuilders.signal("current", target: ref, value: .number(5)),
      DetailBuilders.signal("stale", target: ref, value: .number(7), state: "stale"),
      DetailBuilders.signal("unavailable", target: ref, value: .number(7), state: "unavailable"),
      DetailBuilders.signal("notConfigured", target: ref, value: .number(7), state: "not-configured"),
      DetailBuilders.signal("null", target: ref, value: .null),
      DetailBuilders.signal("infinite", target: ref, value: .number(.infinity)),
      DetailBuilders.signal("nan", target: ref, value: .number(.nan)),
      DetailBuilders.signal("text", target: ref, value: .string("up")),
      DetailBuilders.signal("otherKind", target: TargetRef(id: "host:web01", kind: .known(.service))),
      DetailBuilders.signal("otherID", target: TargetRef(id: "host:db01", kind: .known(.host))),
    ]
    let overview = Self.overview([OverviewBuilders.host("web01")], signals: signals)
    let model = TargetDetailModel.build(key: Self.web01, overview: overview, estate: nil, timeline: nil, memory: nil)
    #expect(model.signals.map(\.id) == ["current", "stale", "unavailable", "notConfigured", "null", "infinite", "nan",
                                        "text"])
    let values = model.signals.map(\.value)
    #expect(values == [.number(5), .number(7), nil, nil, nil, nil, nil, .string("up")])
    #expect(model.signals[1].part == .stale(lastGoodAt: nil, message: nil))
    #expect(!model.signalsMayBeIncomplete)
  }

  @Test("Completeness flags are true at the contract caps and false below")
  func completeness() {
    let ref = TargetRef(id: "host:db01", kind: .known(.host))
    for (count, expected) in [(ContractLimits.signals - 1, false), (ContractLimits.signals, true)] {
      let signals = (0..<count).map { DetailBuilders.signal("s\($0)", target: ref) }
      let overview = Self.overview([OverviewBuilders.host("web01")], signals: signals)
      let model = TargetDetailModel.build(key: Self.web01, overview: overview, estate: nil, timeline: nil, memory: nil)
      #expect(model.signalsMayBeIncomplete == expected)
    }
    for (count, expected) in [(ContractLimits.targetActiveAlerts - 1, false), (ContractLimits.targetActiveAlerts, true)] {
      let host = DetailBuilders.host(OverviewBuilders.host("web01"),
                                     alerts: (0..<count).map { OverviewBuilders.alert("\($0)") })
      let model = TargetDetailModel.build(key: Self.web01, overview: Self.overview([host]), estate: nil, timeline: nil,
                                          memory: nil)
      #expect(model.alertsMayBeIncomplete == expected)
    }
    for (count, expected) in [(ContractLimits.targetChecks - 1, false), (ContractLimits.targetChecks, true)] {
      let host = DetailBuilders.host(OverviewBuilders.host("web01"),
                                     checks: (0..<count).map { DetailBuilders.check("e\($0)") })
      let model = TargetDetailModel.build(key: Self.web01, overview: Self.overview([host]), estate: nil, timeline: nil,
                                          memory: nil)
      #expect(model.checksMayBeIncomplete == expected)
    }
  }

  @Test("Children: overview services then estate services on the host, without duplicates")
  func children() throws {
    let host = OverviewBuilders.host("web01", services: [OverviewBuilders.service("svc:web01/nginx"),
                                                         OverviewBuilders.service("svc:web01/app")])
    let estate = try DetailBuilders.estate(
      hosts: [DetailBuilders.estateHost("web01")],
      services: [DetailBuilders.estateService("svc:web01/db", host: "web01"),
                 DetailBuilders.estateService("svc:web01/nginx", host: "web01"),
                 DetailBuilders.estateService("svc:db01/pg", host: "db01"),
                 DetailBuilders.estateService("svc:web01/cache", host: "web01")])
    let model = TargetDetailModel.build(key: Self.web01, overview: Self.overview([host]), estate: estate,
                                        timeline: nil, memory: nil)
    #expect(model.children.map(\.id) == ["svc:web01/nginx", "svc:web01/app", "svc:web01/db", "svc:web01/cache"])
    #expect(model.parent == nil)
  }

  @Test("Parent: overview host, else the estate host by name, else nil")
  func parent() throws {
    let overview = Self.overview([OverviewBuilders.host("web01", services: [OverviewBuilders.service("svc:web01/nginx")])])
    let fromOverview = TargetDetailModel.build(key: Self.nginx, overview: overview, estate: nil, timeline: nil,
                                               memory: nil)
    #expect(fromOverview.parent == Self.web01)

    let estate = try DetailBuilders.estate(hosts: [DetailBuilders.estateHost("web01", id: "host:web01-declared")],
                                           services: [DetailBuilders.estateService("svc:web01/nginx", host: "web01")])
    let fromEstate = TargetDetailModel.build(key: Self.nginx, overview: Self.overview([]), estate: estate,
                                             timeline: nil, memory: nil)
    #expect(fromEstate.parent == TargetKey(kind: .host, id: "host:web01-declared"))
    #expect(fromEstate.status == .unknown)

    let orphan = try DetailBuilders.estate(services: [DetailBuilders.estateService("svc:web01/nginx", host: "web01")])
    let none = TargetDetailModel.build(key: Self.nginx, overview: nil, estate: orphan, timeline: nil, memory: nil)
    #expect(none.parent == nil)
    #expect(none.presence == .present)
  }

  @Test("Check owner: the endpoint's parent service unless it is the target itself")
  func checkOwner() {
    let nginxRef = TargetRef(id: "svc:web01/nginx", kind: .known(.service))
    let otherRef = TargetRef(id: "svc:web01/app", kind: .known(.service))
    let timeline = TimelineBuilders.timeline(targets: [
      TimelineBuilders.target("endpoint", "web01/own", parent: nginxRef),
      TimelineBuilders.target("endpoint", "web01/other", parent: otherRef),
      TimelineBuilders.target("endpoint", "web01/host", parent: TargetRef(id: "host:web01", kind: .known(.host))),
    ])
    let checks = ["web01/own", "web01/other", "web01/host", "web01/unlisted"].map { DetailBuilders.check($0) }
    let service = DetailBuilders.service(OverviewBuilders.service("svc:web01/nginx"), checks: checks)
    let host = DetailBuilders.host(OverviewBuilders.host("web01"), checks: [DetailBuilders.check("web01/own")],
                                   services: [service])
    let model = TargetDetailModel.build(key: Self.nginx, overview: Self.overview([host]), estate: nil,
                                        timeline: timeline, memory: nil)
    #expect(model.checks.map(\.owner) == [nil, TargetKey(kind: .service, id: "svc:web01/app"), nil, nil])
    #expect(model.checks[0].success == true)
    #expect(model.checks[0].durationMs == 12)
    #expect(model.checks[0].observedAt == Date(timeIntervalSince1970: 1_767_225_600))
    let hostModel = TargetDetailModel.build(key: Self.web01, overview: Self.overview([host]), estate: nil,
                                            timeline: timeline, memory: nil)
    #expect(hostModel.checks.map(\.endpoint) == ["web01/own"])
    #expect(hostModel.checks.map(\.owner) == [Self.nginx])
  }

  @Test("Links: Grafana from the overview, ingress from the overview else the estate, rejected URLs kept as nil")
  func links() throws {
    let service = DetailBuilders.service(OverviewBuilders.service("svc:web01/nginx"), ingressUrl: "javascript:alert(1)")
    let host = DetailBuilders.host(OverviewBuilders.host("web01"),
                                   grafana: GrafanaLink(boardUid: "b", url: "https://grafana.example.com/d/abc"),
                                   services: [service])
    let hostModel = TargetDetailModel.build(key: Self.web01, overview: Self.overview([host]), estate: nil,
                                            timeline: nil, memory: nil)
    #expect(hostModel.links == [ExternalLink(kind: .grafana, url: URL(string: "https://grafana.example.com/d/abc"))])
    let serviceModel = TargetDetailModel.build(key: Self.nginx, overview: Self.overview([host]), estate: nil,
                                               timeline: nil, memory: nil)
    #expect(serviceModel.links == [ExternalLink(kind: .ingress, url: nil)])

    let estate = try DetailBuilders.estate(
      services: [DetailBuilders.estateService("svc:web01/nginx", host: "web01", ingressUrl: "https://app.example.com")])
    let estateModel = TargetDetailModel.build(key: Self.nginx, overview: nil, estate: estate, timeline: nil, memory: nil)
    #expect(estateModel.links == [ExternalLink(kind: .ingress, url: URL(string: "https://app.example.com"))])
    let emptyEstate = try DetailBuilders.estate(
      services: [DetailBuilders.estateService("svc:web01/nginx", host: "web01", ingressUrl: "")])
    let none = TargetDetailModel.build(key: Self.nginx, overview: nil, estate: emptyEstate, timeline: nil, memory: nil)
    #expect(none.links.isEmpty)
  }

  @Test("TargetDetailFacts.alertsFilter returns the host/service facet for the key id")
  func alertsFilter() {
    #expect(TargetDetailFacts.alertsFilter(Self.web01) == FacetSelection(values: [.hostService: ["host:web01"]]))
    #expect(TargetDetailFacts.alertsFilter(Self.nginx) == FacetSelection(values: [.hostService: ["svc:web01/nginx"]]))
  }

  @Test("TargetDetailFacts.estateLive: no estate or no live row is unknown, suppressed wins")
  func estateLive() throws {
    #expect(TargetDetailFacts.estateLive(key: Self.web01, estate: nil).status == .unknown)
    let healthy = EstateTargetState(alertFingerprints: [], availability: OverviewBuilders.availability(),
                                    name: "web01", state: .known(.healthy),
                                    target: TargetRef(id: "host:web01", kind: .known(.host)))
    let estate = try DetailBuilders.estate(hosts: [DetailBuilders.estateHost("web01")], liveTargets: [healthy])
    #expect(TargetDetailFacts.estateLive(key: Self.web01, estate: estate).status == .ok)
    let wrongKind = TargetKey(kind: .service, id: "host:web01")
    #expect(TargetDetailFacts.estateLive(key: wrongKind, estate: estate).status == .unknown)
    let suppressed = try DetailBuilders.estate(
      hosts: [DetailBuilders.estateHost("web01", suppressed: EstateSuppression(class: .known(.excluded),
                                                                               rationale: "r"))],
      liveTargets: [healthy])
    #expect(TargetDetailFacts.estateLive(key: Self.web01, estate: suppressed).status == .suppressed)
  }
}
