import Foundation
import PulseKit

/// A mock read operation whose served fixture can be chosen with `MockServer.select(scenario:for:)` or
/// `MockServer.overrideBody(_:for:)`.
public enum MockOperation: Sendable, Hashable, CustomStringConvertible {
  /// The four view reads (`GET /api/overview`, `/api/alerts`, `/api/estate`, `/api/timeline`).
  case overview, alerts, estate, timeline
  /// Every estate history query, or only `query` (an `EstateQueryID` raw value) when given.
  case historyEstate(query: String?)
  /// Every target history query, or only `query` (a `TargetQueryID` raw value) when given.
  case historyTarget(query: String?)
  /// Alert interval history.
  case historyAlerts
  /// Check history.
  case historyChecks

  /// The `contract/index.json` operation key: `ContractOperation.<case>.rawValue`, e.g. `"GET /api/overview"`.
  public var contractOperation: String { operation.rawValue }

  /// The `ContractOperation` this selects fixtures for.
  var operation: ContractOperation {
    switch self {
    case .overview: .overview
    case .alerts: .alerts
    case .estate: .estate
    case .timeline: .timeline
    case .historyEstate: .estateHistory
    case .historyTarget: .targetHistory
    case .historyAlerts: .alertHistory
    case .historyChecks: .checkHistory
    }
  }

  /// The current view, for identity and ETag bumps; `nil` for history operations.
  var view: ViewKind? {
    switch self {
    case .overview: .overview
    case .alerts: .alerts
    case .estate: .estate
    case .timeline: .timeline
    case .historyEstate, .historyTarget, .historyAlerts, .historyChecks: nil
    }
  }

  /// CLI name: `overview`, `alerts`, `estate`, `timeline`, `history-estate`, `history-estate:<queryId>`,
  /// `history-target`, `history-target:<queryId>`, `history-alerts`, `history-checks`.
  public var description: String {
    switch self {
    case .overview: "overview"
    case .alerts: "alerts"
    case .estate: "estate"
    case .timeline: "timeline"
    case .historyEstate(nil): "history-estate"
    case .historyEstate(let query?): "history-estate:\(query)"
    case .historyTarget(nil): "history-target"
    case .historyTarget(let query?): "history-target:\(query)"
    case .historyAlerts: "history-alerts"
    case .historyChecks: "history-checks"
    }
  }

  /// Parses a CLI name (`description`'s grammar). `nil` for an unknown name, an empty query after `:`, or a query on
  /// an operation that takes none. The query text is not validated here; see `validate(scenario:)`.
  public init?(argument: String) {
    let name: Substring
    let query: String?
    if let colon = argument.firstIndex(of: ":") {
      name = argument[..<colon]
      let rest = String(argument[argument.index(after: colon)...])
      guard !rest.isEmpty else { return nil }
      query = rest
    } else {
      name = Substring(argument)
      query = nil
    }
    switch (name, query) {
    case ("overview", nil): self = .overview
    case ("alerts", nil): self = .alerts
    case ("estate", nil): self = .estate
    case ("timeline", nil): self = .timeline
    case ("history-estate", _): self = .historyEstate(query: query)
    case ("history-target", _): self = .historyTarget(query: query)
    case ("history-alerts", nil): self = .historyAlerts
    case ("history-checks", nil): self = .historyChecks
    default: return nil
    }
  }

  /// Checks a scoped query against PulseKit's `EstateQueryID(rawValue:)` / `TargetQueryID(rawValue:)`.
  /// - Throws: `.unknownScenario(operation: description, scenario:)` when the query id is unknown. The router answers
  ///   an unknown query id with `error-query-not-found` before any selection is consulted, so such a selection could
  ///   never apply.
  func validate(scenario: String) throws(MockServerError) {
    switch self {
    case .historyEstate(let query?) where EstateQueryID(rawValue: query) == nil:
      throw .unknownScenario(operation: description, scenario: scenario)
    case .historyTarget(let query?) where TargetQueryID(rawValue: query) == nil:
      throw .unknownScenario(operation: description, scenario: scenario)
    default:
      return
    }
  }

  /// The lookup keys for a matched route, most specific first. The drilldown id, endpoint and `range` never take part
  /// in matching.
  static func keys(for route: MockRoute) -> [MockOperation] {
    switch route {
    case .overview: [.overview]
    case .alerts: [.alerts]
    case .estate: [.estate]
    case .timeline: [.timeline]
    case .estateHistory(let queryID, _): [.historyEstate(query: queryID), .historyEstate(query: nil)]
    case .targetHistory(_, let queryID, _): [.historyTarget(query: queryID), .historyTarget(query: nil)]
    case .alertHistory: [.historyAlerts]
    case .checkHistory: [.historyChecks]
    case .session, .events: []
    }
  }
}
