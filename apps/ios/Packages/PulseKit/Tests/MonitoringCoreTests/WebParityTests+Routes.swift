import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

extension WebParityTests {
  typealias Grammar = MonitoringRouteGrammar

  /// The app's alerts params for `filters` with `tab` dropped (web links carry no tab).
  static func alertsParamsWithoutTab(_ filters: FacetSelection) -> [String: String] {
    var params = Grammar.encode(.alerts(tab: .firing, filters: filters)).params
    params[Grammar.Key.tab] = nil
    return params
  }

  /// The web's `URLSearchParams` encodes `:`, `,` and `/`, which the app keeps; undo just those three so the two
  /// query strings can be compared as text.
  static func appEncodingOfWebQuery(_ query: String) -> String {
    query.replacingOccurrences(of: "%3A", with: ":").replacingOccurrences(of: "%2C", with: ",")
      .replacingOccurrences(of: "%2F", with: "/")
  }

  /// `keys`: the web's `QUERY_KEYS` equal `Facet.queryKey` plus `sel` (the web's alert selection key, which the app's
  /// alerts route ignores). `encode`: the app's query for the selection, without `tab`, decodes to the web's params
  /// and equals the web's string up to the three characters the app leaves unencoded. `decode`: the web query parsed
  /// by the grammar and reduced with `resolveTargetAlias` equals the web's facets as sets, or the grammar rejects the
  /// named parameter.
  @Test(arguments: ParityCorpus.cases("alertRoutes"))
  func alertRoutes(_ c: ParityCase) throws {
    if c.id == "keys" {
      let keys = try c.expected.decode([String: String].self)
      #expect(Set(keys.values) == Set(Facet.allCases.map(\.queryKey)).union([Grammar.Key.sel]), "\(c)")
      for facet in Facet.allCases {
        #expect(keys[facet.rawValue] == facet.queryKey, "\(c) \(facet)")
      }
      #expect(keys["selected"] == Grammar.Key.sel, "\(c)")
      return
    }
    if c.id.hasPrefix("encode/") {
      let selection = try FacetSelection(parity: try #require(c.args["selection"]))
      let webQuery = try #require(c.expected["query"]).decode(String.self)
      let appParams = Self.alertsParamsWithoutTab(selection)
      #expect(appParams == RouteDecode.parseQuery(webQuery), "\(c)")
      let appQuery = Grammar.query(path: Grammar.Path.alerts, params: appParams)
      #expect(appQuery == Self.appEncodingOfWebQuery(webQuery), "\(c)")
      let fullQuery = Grammar.query(path: Grammar.Path.alerts,
                                    params: Grammar.encode(.alerts(tab: .firing, filters: selection)).params)
      let parsed = Grammar.parse(path: Grammar.Path.alerts, params: RouteDecode.parseQuery(fullQuery))
      #expect(parsed == .success(.alerts(tab: .firing, filters: selection)), "\(c)")
      return
    }
    let query = try #require(c.args["query"]).decode(String.self)
    let available = try #require(c.args["available"]).decode([String]?.self).map(Set.init)
    let appRejects = try #require(c.expected["appRejects"]).decode(String?.self)
    let result = Grammar.parse(path: Grammar.Path.alerts, params: RouteDecode.parseQuery(query))
    if let appRejects {
      #expect(result == .failure(RouteParameterError(name: appRejects)), "\(c)")
      return
    }
    guard case .success(.alerts(let tab, let filters)) = result else {
      Issue.record("\(c): expected an alerts route, got \(result)")
      return
    }
    #expect(tab == .firing, "\(c)")
    #expect(try #require(c.expected["selected"]).decode(String?.self) == nil, "\(c)")
    let resolved = Grammar.resolveTargetAlias(filters, available: available)
    let expected = try c.expected["facets"].map { try FacetSelection(parity: $0) } ?? .none
    for facet in Facet.allCases {
      let app = resolved.values[facet] ?? []
      let web = expected.values[facet] ?? []
      if facet == .hostService, app.contains(where: { $0.hasPrefix("host:host:") || $0.hasPrefix("service:svc:") }) {
        // The app keeps a legacy `hs` value verbatim; the web normalises it when the payload does not carry it.
        // That is the documented difference: the web value is the normalised app value.
        #expect(Set(app.map(Grammar.normaliseLegacyRef)) == web, "\(c) \(facet)")
        #expect(app == Set(query.dropFirst("hs=".count).split(separator: ",").map(String.init)), "\(c) verbatim")
        continue
      }
      #expect(app == web, "\(c) \(facet)")
    }
  }

  /// Each pinned interval's fallback (zero or several matching alerts) Firing selection, encoded as an alerts
  /// route, gives the web's `swimIntervalHref` query (without `tab`, and up to the three characters the app leaves
  /// unencoded); the web query parses back to the same route.
  @Test(arguments: ParityCorpus.cases("swimHref"))
  func swimHref(_ c: ParityCase) throws {
    let raw = try #require(c.args["interval"]).decode(ParitySwimInterval.self)
    let interval = SwimInterval(laneID: raw.laneId, alertname: raw.alertname,
                                severity: SeverityKey(rawValue: raw.severity) ?? .unknown, target: raw.target,
                                unmatched: raw.unmatched, start: raw.start, end: raw.end)
    let href = try #require(c.expected["href"]).decode(String.self)
    let prefix = "/alerts?"
    #expect(href.hasPrefix(prefix), "\(c)")
    let webQuery = String(href.dropFirst(prefix.count))
    let selection = IntervalNavigation.firingSelection(for: interval)
    let appParams = Self.alertsParamsWithoutTab(selection)
    #expect(appParams == RouteDecode.parseQuery(webQuery), "\(c)")
    #expect(Grammar.query(path: Grammar.Path.alerts, params: appParams) == Self.appEncodingOfWebQuery(webQuery), "\(c)")
    let parsed = Grammar.parse(path: Grammar.Path.alerts, params: RouteDecode.parseQuery(webQuery))
    #expect(parsed == .success(.alerts(tab: .firing, filters: selection)), "\(c)")
    #expect(try #require(c.expected["laneId"]).decode(String.self) == interval.laneID, "\(c)")
    #expect(try #require(c.expected["start"]).decode(Double.self) == interval.start, "\(c)")
  }
}

/// The web's swimlane interval as pinned in `swimHref` args.
struct ParitySwimInterval: Decodable {
  let alertname: String
  let end: Double
  let laneId: String
  let severity: String
  let start: Double
  let target: TargetRef?
  let unmatched: Bool
}
