import Foundation
import PulseKit
import PulseMock
import Testing
@testable import MonitoringCore

@Suite("MonitoringRouteGrammar validates, encodes and round-trips pulse://open routes")
struct MonitoringRouteGrammarTests {
  typealias G = MonitoringRouteGrammar

  static func parse(_ path: String, _ params: [String: String]) -> Result<MonitoringRoute, RouteParameterError> {
    G.parse(path: path, params: params)
  }

  static func rejected(_ name: String) -> Result<MonitoringRoute, RouteParameterError> {
    .failure(RouteParameterError(name: name))
  }

  /// Encode, percent-encode, decode as the router does, then parse.
  static func roundTrip(_ route: MonitoringRoute) -> Result<MonitoringRoute, RouteParameterError> {
    let (path, params) = G.encode(route)
    let decoded = RouteDecode.parseQuery(G.query(path: path, params: params))
    return G.parse(path: path, params: decoded)
  }

  // MARK: Examples and defaults

  @Test("each documented example parses or encodes as shown")
  func examples() {
    #expect(Self.parse("alert", ["fp": "0123456789abcdef"]) == .success(.alert(fingerprint: "0123456789abcdef")))
    #expect(Self.parse("alert", ["fp": "0123456789ABCDEF"]) == Self.rejected("fp"))
    #expect(Self.parse("target", ["kind": "endpoint", "id": "web01/grafana"]) == Self.rejected("kind"))
    let alerts = Self.parse("alerts", ["sev": "warning,critical", "target": "host:web01", "kiosk": "1"])
    #expect(alerts == .success(.alerts(tab: .firing, filters: FacetSelection(values: [
      .severity: ["critical", "warning"], .hostService: ["host:web01", "endpoint:host:web01"]]))))
    #expect(Self.parse("alerts", ["ack": "maybe"]) == Self.rejected("ack"))
    #expect(Self.parse("timeline", ["range": "6h", "sel": "host:host:web01"])
            == .success(.timeline(range: .h6, selected: "host:web01")))
    let encoded = G.encode(.alerts(tab: .firing, filters: FacetSelection(values: [.severity: ["warning", "critical"]])))
    #expect(encoded.path == "alerts")
    #expect(encoded.params == ["tab": "firing", "sev": "critical,warning"])
    let url = G.url(for: .target(TargetKey(kind: .service, id: "svc:web01/nginx")), server: nil)
    #expect(url?.absoluteString == "pulse://open/target?kind=service&id=svc:web01/nginx")
    #expect(Self.parse("target", ["kind": "host", "id": "host:web01"])
            == .success(.target(TargetKey(kind: .host, id: "host:web01"))))
  }

  @Test("absent optional keys give the default tab and range, and no filters")
  func defaults() {
    #expect(Self.parse("alerts", [:]) == .success(.alerts(tab: .firing, filters: .none)))
    #expect(Self.parse("estate", [:]) == .success(.estate(tab: .inventory)))
    #expect(Self.parse("timeline", [:]) == .success(.timeline(range: .h24, selected: nil)))
    for tab in AlertsTab.allCases {
      #expect(Self.parse("alerts", ["tab": tab.rawValue]) == .success(.alerts(tab: tab, filters: .none)))
    }
    for tab in EstateTab.allCases {
      #expect(Self.parse("estate", ["tab": tab.rawValue]) == .success(.estate(tab: tab)))
    }
    for range in RangeID.allCases {
      #expect(Self.parse("timeline", ["range": range.rawValue]) == .success(.timeline(range: range, selected: nil)))
    }
    #expect(G.Path.all == ["alert", "target", "alerts", "estate", "timeline"])
  }

  // MARK: Rejections

  struct Rejection: Sendable, CustomTestStringConvertible {
    let label: String
    let path: String
    let params: [String: String]
    let name: String
    var testDescription: String { label }
  }

  static let long513 = "host:" + String(repeating: "a", count: 508)
  static let control = "host:web\u{0007}01"

  nonisolated static let rejections: [Rejection] = {
    let tooManyValues = (0...64).map { "v\($0)" }.joined(separator: ",")
    let longValue = String(repeating: "x", count: 1025)
    let longParam = String(repeating: "x", count: 4097)
    let facetKeys = Facet.allCases.filter { $0 != .ack }.map(\.queryKey)
    var cases: [Rejection] = [
      .init(label: "fp missing", path: "alert", params: [:], name: "fp"),
      .init(label: "fp empty", path: "alert", params: ["fp": ""], name: "fp"),
      .init(label: "fp upper case", path: "alert", params: ["fp": "0123456789ABCDEF"], name: "fp"),
      .init(label: "fp 15 chars", path: "alert", params: ["fp": "0123456789abcde"], name: "fp"),
      .init(label: "fp 17 chars", path: "alert", params: ["fp": "0123456789abcdef0"], name: "fp"),
      .init(label: "fp non-hex", path: "alert", params: ["fp": "0123456789abcdeg"], name: "fp"),
      .init(label: "kind missing", path: "target", params: ["id": "host:web01"], name: "kind"),
      .init(label: "kind empty", path: "target", params: ["kind": "", "id": "host:web01"], name: "kind"),
      .init(label: "kind endpoint", path: "target", params: ["kind": "endpoint", "id": "x"], name: "kind"),
      .init(label: "kind unknown", path: "target", params: ["kind": "cluster", "id": "x"], name: "kind"),
      .init(label: "kind Host", path: "target", params: ["kind": "Host", "id": "x"], name: "kind"),
      .init(label: "id missing", path: "target", params: ["kind": "host"], name: "id"),
      .init(label: "id empty", path: "target", params: ["kind": "host", "id": ""], name: "id"),
      .init(label: "id 513 bytes", path: "target", params: ["kind": "host", "id": long513], name: "id"),
      .init(label: "id control", path: "target", params: ["kind": "host", "id": control], name: "id"),
      .init(label: "target 513 bytes", path: "alerts", params: ["target": long513], name: "target"),
      .init(label: "target control", path: "alerts", params: ["target": control], name: "target"),
      .init(label: "sel 513 bytes", path: "timeline", params: ["sel": long513], name: "sel"),
      .init(label: "sel control", path: "timeline", params: ["sel": control], name: "sel"),
      .init(label: "sel bare prefix", path: "timeline", params: ["sel": "host:"], name: "sel"),
      .init(label: "sel no prefix", path: "timeline", params: ["sel": "web01"], name: "sel"),
      .init(label: "sel endpoint", path: "timeline", params: ["sel": "endpoint:web01"], name: "sel"),
      .init(label: "alerts tab unknown", path: "alerts", params: ["tab": "bogus"], name: "tab"),
      .init(label: "estate tab unknown", path: "estate", params: ["tab": "firing"], name: "tab"),
      .init(label: "range unknown", path: "timeline", params: ["range": "30d"], name: "range"),
      .init(label: "ack maybe", path: "alerts", params: ["ack": "maybe"], name: "ack"),
      .init(label: "ack one bad of two", path: "alerts", params: ["ack": "acked,Acked"], name: "ack"),
      .init(label: "unknown path", path: "dashboard", params: [:], name: "path"),
      .init(label: "empty path", path: "", params: [:], name: "path"),
    ]
    for key in facetKeys + ["ack"] {
      cases.append(.init(label: "\(key) 65 values", path: "alerts", params: [key: tooManyValues], name: key))
      cases.append(.init(label: "\(key) 1025-byte value", path: "alerts", params: [key: longValue], name: key))
      cases.append(.init(label: "\(key) 4097-byte param", path: "alerts", params: [key: longParam], name: key))
      cases.append(.init(label: "\(key) control", path: "alerts", params: [key: "a,\u{0000}"], name: key))
    }
    return cases
  }()

  @Test(arguments: rejections)
  func rejects(_ r: Rejection) {
    let result = G.parse(path: r.path, params: r.params)
    #expect(result == Self.rejected(r.name), "\(r.label)")
  }

  @Test("rejection names are constants, never input text")
  func namesAreConstants() {
    let allowed = Set([G.Key.fp, G.Key.kind, G.Key.id, G.Key.tab, G.Key.target, G.Key.range, G.Key.sel, G.Key.path])
      .union(Facet.allCases.map(\.queryKey))
    for r in Self.rejections {
      if case .failure(let error) = G.parse(path: r.path, params: r.params) {
        #expect(allowed.contains(error.name), "\(r.label)")
      }
    }
  }

  @Test("limits at the boundary are accepted")
  func boundaries() {
    let id512 = "host:" + String(repeating: "a", count: 507)
    #expect(Self.parse("target", ["kind": "host", "id": id512]) == .success(.target(TargetKey(kind: .host, id: id512))))
    let sixtyFour = (0..<64).map { "v\($0)" }
    let alerts = Self.parse("alerts", ["sev": sixtyFour.joined(separator: ",")])
    #expect(alerts == .success(.alerts(tab: .firing, filters: FacetSelection(values: [.severity: Set(sixtyFour)]))))
    let value1024 = String(repeating: "x", count: 1024)
    #expect(Self.parse("alerts", ["group": value1024])
            == .success(.alerts(tab: .firing, filters: FacetSelection(values: [.group: [value1024]]))))
    // Duplicates count once, so 65 elements naming 64 distinct values pass.
    let duplicated = (sixtyFour + ["v0"]).joined(separator: ",")
    #expect(Self.parse("alerts", ["sev": duplicated])
            == .success(.alerts(tab: .firing, filters: FacetSelection(values: [.severity: Set(sixtyFour)]))))
    #expect(Self.parse("timeline", ["sel": "svc:a"]) == .success(.timeline(range: .h24, selected: "svc:a")))
    #expect(Self.parse("alerts", ["ack": "acked,unacked"])
            == .success(.alerts(tab: .firing, filters: FacetSelection(values: [.ack: ["acked", "unacked"]]))))
  }

  // MARK: Order, unknown keys, empty values

  @Test("the first failing check in parameter order decides the error")
  func firstFailureWins() {
    #expect(Self.parse("alerts", ["tab": "bogus", "sev": String(repeating: "x", count: 4097)]) == Self.rejected("tab"))
    #expect(Self.parse("alerts", ["sev": "\u{0001}", "ack": "maybe"]) == Self.rejected("sev"))
    #expect(Self.parse("alerts", ["hs": "\u{0001}", "family": "\u{0001}"]) == Self.rejected("hs"))
    #expect(Self.parse("alerts", ["ack": "maybe", "target": ""]) == Self.rejected("ack"))
    #expect(Self.parse("alerts", ["family": "\u{0001}", "target": Self.long513]) == Self.rejected("family"))
    #expect(Self.parse("target", ["kind": "endpoint", "id": ""]) == Self.rejected("kind"))
    #expect(Self.parse("timeline", ["range": "2h", "sel": "x"]) == Self.rejected("range"))
  }

  @Test("keys a path does not own are ignored")
  func unknownKeysIgnored() {
    #expect(Self.parse("alerts", ["kiosk": "1", "rotate": "30", "sel": "\u{0001}"]) == .success(.alerts(tab: .firing, filters: .none)))
    #expect(Self.parse("timeline", ["end": "bogus", "zoom": "2", "kiosk": "1", "rotate": "x"])
            == .success(.timeline(range: .h24, selected: nil)))
    #expect(Self.parse("estate", ["sev": "\u{0001}", "q": "web"]) == .success(.estate(tab: .inventory)))
    #expect(Self.parse("alert", ["fp": "0123456789abcdef", "tab": "bogus"]) == .success(.alert(fingerprint: "0123456789abcdef")))
    #expect(Self.parse("target", ["kind": "host", "id": "host:a", "range": "x"])
            == .success(.target(TargetKey(kind: .host, id: "host:a"))))
  }

  @Test("an empty optional value is absent and empty list elements are dropped")
  func emptyValues() {
    #expect(Self.parse("alerts", ["tab": "", "sev": "", "target": "", "ack": ""]) == .success(.alerts(tab: .firing, filters: .none)))
    #expect(Self.parse("estate", ["tab": ""]) == .success(.estate(tab: .inventory)))
    #expect(Self.parse("timeline", ["range": "", "sel": ""]) == .success(.timeline(range: .h24, selected: nil)))
    let both = FacetSelection(values: [.severity: ["critical", "warning"]])
    #expect(Self.parse("alerts", ["sev": "critical,,warning"]) == .success(.alerts(tab: .firing, filters: both)))
    #expect(Self.parse("alerts", ["sev": "critical,warning,"]) == .success(.alerts(tab: .firing, filters: both)))
    #expect(Self.parse("alerts", ["sev": ",,"]) == .success(.alerts(tab: .firing, filters: .none)))
    // Values are verbatim: no trimming or case folding.
    #expect(Self.parse("alerts", ["sev": " Critical "])
            == .success(.alerts(tab: .firing, filters: FacetSelection(values: [.severity: [" Critical "]]))))
  }

  // MARK: Legacy refs and the target alias

  @Test("sel legacy refs are normalised and hs is kept verbatim")
  func legacyRefs() {
    #expect(G.normaliseLegacyRef("host:host:web01") == "host:web01")
    #expect(G.normaliseLegacyRef("service:svc:web01/nginx") == "svc:web01/nginx")
    #expect(G.normaliseLegacyRef("host:web01") == "host:web01")
    #expect(G.normaliseLegacyRef("svc:svc:x") == "svc:svc:x")
    #expect(Self.parse("timeline", ["sel": "service:svc:web01/nginx"])
            == .success(.timeline(range: .h24, selected: "svc:web01/nginx")))
    #expect(Self.parse("alerts", ["hs": "host:host:web01"])
            == .success(.alerts(tab: .firing, filters: FacetSelection(values: [.hostService: ["host:host:web01"]]))))
  }

  @Test("target= expands into hs and the pair reduces against the payload")
  func targetAlias() {
    #expect(G.expandTargetAlias("host:web01") == ["host:web01", "endpoint:host:web01"])
    let merged = Self.parse("alerts", ["hs": "svc:a", "target": "host:web01"])
    #expect(merged == .success(.alerts(tab: .firing, filters: FacetSelection(values: [
      .hostService: ["svc:a", "host:web01", "endpoint:host:web01"]]))))
    // `target` is never emitted.
    let sel = FacetSelection(values: [.hostService: ["host:web01", "endpoint:host:web01"], .severity: ["critical"]])
    #expect(G.encode(.alerts(tab: .firing, filters: sel)).params["target"] == nil)

    let pair: Set<String> = ["host:web01", "endpoint:host:web01"]
    func resolved(_ available: Set<String>?) -> Set<String>? {
      G.resolveTargetAlias(sel, available: available).values[.hostService]
    }
    #expect(resolved(nil) == ["host:web01"])
    #expect(resolved(["host:web01", "svc:x"]) == ["host:web01"])
    #expect(resolved(["endpoint:host:web01"]) == ["endpoint:host:web01"])
    #expect(resolved(pair) == pair)
    #expect(resolved(["svc:other"]) == ["host:web01"])
    #expect(G.resolveTargetAlias(sel, available: nil).values[.severity] == ["critical"])
    // A lone value is not a pair and is kept.
    let lone = FacetSelection(values: [.hostService: ["host:web01", "svc:x"]])
    #expect(G.resolveTargetAlias(lone, available: []) == lone)
    #expect(G.resolveTargetAlias(.none, available: nil) == .none)
  }

  // MARK: Encode, query and URL

  @Test("encode sorts facet values by UTF-16 code units and always emits tab and range")
  func encodeOrder() {
    let values: Set<String> = ["b", "B", "a", "é", "Z", "aa", "😀", "\u{FFFD}"]
    let params = G.encode(.alerts(tab: .catalog, filters: FacetSelection(values: [.group: values]))).params
    let expected = values.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }.joined(separator: ",")
    #expect(params["group"] == expected)
    // U+FFFD sorts after the surrogate pair of 😀 in UTF-16, unlike Unicode scalar order.
    #expect(params["group"]?.hasSuffix("😀,\u{FFFD}") == true)
    #expect(params["tab"] == "catalog")
    #expect(G.encode(.alerts(tab: .firing, filters: .none)).params == ["tab": "firing"])
    #expect(G.encode(.estate(tab: .inventory)).params == ["tab": "inventory"])
    #expect(G.encode(.timeline(range: .h24, selected: nil)).params == ["range": "24h"])
    #expect(G.encode(.timeline(range: .d7, selected: "svc:x")).params == ["range": "7d", "sel": "svc:x"])
  }

  @Test("query keeps unreserved characters and , : / and encodes the rest upper-case")
  func queryEncoding() {
    #expect(G.query(path: "alerts", params: ["ack": "acked", "hs": "host:a/b", "tab": "firing", "sev": "a,b"])
            == "tab=firing&sev=a,b&hs=host:a/b&ack=acked")
    #expect(G.query(path: "alerts", params: ["group": "a+b c%&=#é"]) == "group=a%2Bb%20c%25%26%3D%23%C3%A9")
    #expect(G.query(path: "alerts", params: ["zz": "1", "tab": "firing", "b": "2"]) == "tab=firing&b=2&zz=1")
    #expect(G.query(path: "alerts", params: [:]) == "")
    #expect(G.query(path: "alerts", params: ["group": "-._~AZaz09"]) == "group=-._~AZaz09")
  }

  @Test("url uses the canonical key order, appends the server and refuses more than 2048 bytes")
  func urls() throws {
    let route = MonitoringRoute.alerts(tab: .silences, filters: FacetSelection(values: [
      .ack: ["unacked"], .hostService: ["host:web01"], .severity: ["warning", "critical"], .state: ["firing"],
      .group: ["g"], .ruleFamily: ["f"]]))
    let url = try #require(G.url(for: route, server: "<server-id>"))
    #expect(url.absoluteString
            == "pulse://open/alerts?tab=silences&sev=critical,warning&state=firing&group=g&hs=host:web01&family=f&ack=unacked&server=%3Cserver-id%3E")
    #expect(G.url(for: .timeline(range: .h1, selected: "host:a"), server: nil)?.absoluteString
            == "pulse://open/timeline?range=1h&sel=host:a")
    #expect(G.url(for: .alert(fingerprint: "0123456789abcdef"), server: nil)?.absoluteString
            == "pulse://open/alert?fp=0123456789abcdef")
    let prefix = "pulse://open/target?kind=host&id="
    let fits = MonitoringRoute.target(TargetKey(kind: .host, id: String(repeating: "a", count: 2048 - prefix.utf8.count)))
    #expect(G.url(for: fits, server: nil)?.absoluteString.utf8.count == 2048)
    let over = MonitoringRoute.target(TargetKey(kind: .host, id: String(repeating: "a", count: 2049 - prefix.utf8.count)))
    #expect(G.url(for: over, server: nil) == nil)
    // Percent-encoding counts: 700 × "é" is 1400 bytes, encoded 4200.
    let encoded = MonitoringRoute.target(TargetKey(kind: .host, id: String(repeating: "é", count: 700)))
    #expect(G.url(for: encoded, server: nil) == nil)
  }

  // MARK: Round trip

  static let specialValues = ["a+b", "a b", "100%", "a&b=c", "café", "日本語 ☃", "host:web01/nginx", "%2B", "+",
                              "=", "a=b&c", "x?y#z", "🙂", "endpoint:web01/grafana", "~-._"]

  @Test("values with reserved and non-ASCII characters survive the round trip")
  func specialRoundTrip() {
    for value in Self.specialValues {
      for facet in Facet.allCases where facet != .ack {
        let route = MonitoringRoute.alerts(tab: .firing, filters: FacetSelection(values: [facet: [value]]))
        #expect(Self.roundTrip(route) == .success(route), "\(facet) \(value)")
      }
      let target = MonitoringRoute.target(TargetKey(kind: .service, id: value))
      #expect(Self.roundTrip(target) == .success(target), "id \(value)")
      let sel = MonitoringRoute.timeline(range: .h6, selected: "svc:" + value)
      #expect(Self.roundTrip(sel) == .success(sel), "sel \(value)")
    }
    let all = MonitoringRoute.alerts(tab: .catalog, filters: FacetSelection(values: [.group: Set(Self.specialValues)]))
    #expect(Self.roundTrip(all) == .success(all))
    for route in [MonitoringRoute.alert(fingerprint: "0123456789abcdef"), .estate(tab: .findings),
                  .timeline(range: .d7, selected: nil), .alerts(tab: .silences, filters: .none)] {
      #expect(Self.roundTrip(route) == .success(route))
    }
  }

  /// Routes built from every accepted alerts response fixture's facet values (values containing the delimiter or
  /// beyond the limits are skipped: they cannot round-trip by design).
  static func fixtureRoutes() throws -> [MonitoringRoute] {
    let catalog = try FixtureCatalog.locate()
    let entries = try catalog.entries().filter {
      $0.operation == ContractOperation.alerts.rawValue && $0.kind.known == .response && $0.expect == .accept
    }
    var routes: [MonitoringRoute] = []
    for entry in entries {
      let payload = try JSONDecoder().decode(AlertsPayload.self, from: catalog.data(for: entry))
      let values = AlertFacets.values(payload)
      var firsts: [Facet: Set<String>] = [:]
      for facet in Facet.allCases {
        let usable = (values[facet] ?? []).filter {
          !$0.contains(",") && !$0.isEmpty && $0.utf8.count <= G.Limits.maxFacetValueBytes
            && !G.hasControlCharacter($0)
        }
        for value in usable.prefix(64) {
          routes.append(.alerts(tab: .firing, filters: FacetSelection(values: [facet: [value]])))
        }
        if !usable.isEmpty { firsts[facet] = Set(usable.prefix(3)) }
      }
      for tab in AlertsTab.allCases { routes.append(.alerts(tab: tab, filters: FacetSelection(values: firsts))) }
      for alert in payload.alerts where G.isFingerprint(alert.fingerprint) {
        routes.append(.alert(fingerprint: alert.fingerprint))
      }
      for alert in payload.alerts {
        if let ref = alert.target, let key = TargetKey(ref), G.isValidID(key.id) { routes.append(.target(key)) }
      }
    }
    return routes
  }

  @Test("parse(decode(query(encode(r)))) == .success(r) for fixture-derived routes")
  func fixtureRoundTrip() throws {
    let routes = try Self.fixtureRoutes()
    #expect(routes.count > 50)
    for route in routes {
      let result = Self.roundTrip(route)
      #expect(result == .success(route), "\(route)")
    }
  }

  // MARK: Push targets

  @Test("pushRoute maps every push-payload fixture per the push table")
  func pushRoutes() throws {
    let catalog = try FixtureCatalog.locate()
    let entries = try catalog.entries().filter { $0.operation == "push-payload" }
    #expect(entries.count >= 18)
    for entry in entries {
      let object = try JSONSerialization.jsonObject(with: catalog.data(for: entry)) as? [String: Any]
      let pulse = try #require(object?["pulse"] as? [String: Any], "\(entry)")
      let target = try #require(pulse["target"] as? [String: Any], "\(entry)")
      let screen = try #require(target["screen"] as? String, "\(entry)")
      let fingerprint = target["fingerprint"] as? String
      let route = G.pushRoute(screen: screen, fingerprint: fingerprint)
      let expected: PushTargetRoute
      switch (entry.scenario, screen) {
      case ("unknown-enum-push-target-screen", _):
        expected = .home
      case (_, "alert"):
        expected = .route(.alert(fingerprint: try #require(fingerprint, "\(entry)")))
      case (_, "alerts"):
        expected = .route(.alerts(tab: .firing, filters: .none))
      case ("test", "home"):
        expected = .home
      default:
        Issue.record("\(entry) has an unexpected screen")
        continue
      }
      #expect(route == expected, "\(entry)")
    }
    let scenarios = Set(entries.map(\.scenario))
    #expect(scenarios.isSuperset(of: ["firing-critical", "summary-mixed", "test", "unknown-enum-push-target-screen"]))
  }

  @Test("pushRoute: a missing or non-pattern fingerprint opens Firing; unknown screens open home")
  func pushRouteEdges() {
    let firing = PushTargetRoute.route(.alerts(tab: .firing, filters: .none))
    #expect(G.pushRoute(screen: "alert", fingerprint: nil) == firing)
    #expect(G.pushRoute(screen: "alert", fingerprint: "0") == firing)
    #expect(G.pushRoute(screen: "alert", fingerprint: "00000000000000AB") == firing)
    #expect(G.pushRoute(screen: "alert", fingerprint: "00000000000000ab") == .route(.alert(fingerprint: "00000000000000ab")))
    #expect(G.pushRoute(screen: "alerts", fingerprint: "00000000000000ab") == firing)
    #expect(G.pushRoute(screen: "home", fingerprint: nil) == .home)
    #expect(G.pushRoute(screen: "future-value", fingerprint: "0000000000000001") == .home)
    #expect(G.pushRoute(screen: "", fingerprint: nil) == .home)
  }

  // MARK: Web pins not carried by the parity file

  /// The fingerprint pattern and facet delimiter are web constants with no parity case; read them from the web
  /// source in this repository.
  @Test("the fingerprint pattern and facet delimiter match the web constants")
  func webSourcePins() throws {
    let root = try FixtureCatalog.locate().resolvedRoot.deletingLastPathComponent()
    let push = try String(contentsOf: root.appending(path: "apps/web/src/server/push/constants.ts"), encoding: .utf8)
    #expect(push.contains("AM_FINGERPRINT_PATTERN: RegExp = /^[0-9a-f]{\(G.Limits.fingerprintLength)}$/;"))
    let alerts = try String(contentsOf: root.appending(path: "apps/web/src/client/views/alerts/url-state.ts"),
                            encoding: .utf8)
    #expect(alerts.contains("FACET_DELIMITER = \"\(G.facetDelimiter)\";"))
  }
}
