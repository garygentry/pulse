import Foundation
import PulseKit

/// A mock operation (a read, a push write, a follow or a mutation) whose served fixture can be chosen with `MockServer.select(scenario:for:)` or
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
  /// `POST /api/push/pairings/redeem`. CLI name `pairing-redeem`.
  case pairingRedeem
  /// `PUT /api/push/device`. CLI name `device-register`.
  case deviceRegister
  /// `DELETE /api/push/device`. CLI name `device-remove`.
  case deviceRemove
  /// `POST /api/mutations/acks`. CLI name `mutation-ack`.
  case acknowledge
  /// `POST /api/mutations/acks/remove`. CLI name `mutation-ack-remove`.
  case removeAcknowledgement
  /// `POST /api/mutations/silences`. CLI name `mutation-silence`.
  case createSilence
  /// `POST /api/mutations/silences/expire`. CLI name `mutation-silence-expire`.
  case expireSilence
  /// `PUT /api/push/device/follows/:fingerprint`. CLI name `follow`.
  case follow
  /// `DELETE /api/push/device/follows/:fingerprint`. CLI name `unfollow`.
  case unfollow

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
    case .pairingRedeem: .pairingRedeem
    case .deviceRegister: .deviceRegister
    case .deviceRemove: .deviceRemove
    case .acknowledge: .acknowledge
    case .removeAcknowledgement: .removeAcknowledgement
    case .createSilence: .createSilence
    case .expireSilence: .expireSilence
    case .follow: .follow
    case .unfollow: .unfollow
    }
  }

  /// The current view, for identity and ETag bumps; `nil` for history, push, follow and mutation operations.
  var view: ViewKind? {
    switch self {
    case .overview: .overview
    case .alerts: .alerts
    case .estate: .estate
    case .timeline: .timeline
    case .historyEstate, .historyTarget, .historyAlerts, .historyChecks: nil
    case .pairingRedeem, .deviceRegister, .deviceRemove: nil
    case .acknowledge, .removeAcknowledgement, .createSilence, .expireSilence, .follow, .unfollow: nil
    }
  }

  /// CLI name: `overview`, `alerts`, `estate`, `timeline`, `history-estate`, `history-estate:<queryId>`,
  /// `history-target`, `history-target:<queryId>`, `history-alerts`, `history-checks`, `pairing-redeem`,
  /// `device-register`, `device-remove`, `mutation-ack`, `mutation-ack-remove`, `mutation-silence`,
  /// `mutation-silence-expire`, `follow`, `unfollow`.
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
    case .pairingRedeem: "pairing-redeem"
    case .deviceRegister: "device-register"
    case .deviceRemove: "device-remove"
    case .acknowledge: "mutation-ack"
    case .removeAcknowledgement: "mutation-ack-remove"
    case .createSilence: "mutation-silence"
    case .expireSilence: "mutation-silence-expire"
    case .follow: "follow"
    case .unfollow: "unfollow"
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
    case ("pairing-redeem", nil): self = .pairingRedeem
    case ("device-register", nil): self = .deviceRegister
    case ("device-remove", nil): self = .deviceRemove
    case ("mutation-ack", nil): self = .acknowledge
    case ("mutation-ack-remove", nil): self = .removeAcknowledgement
    case ("mutation-silence", nil): self = .createSilence
    case ("mutation-silence-expire", nil): self = .expireSilence
    case ("follow", nil): self = .follow
    case ("unfollow", nil): self = .unfollow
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
    case .pairingRedeem: [.pairingRedeem]
    case .deviceRegister: [.deviceRegister]
    case .deviceRemove: [.deviceRemove]
    case .mutationAck: [.acknowledge]
    case .mutationAckRemove: [.removeAcknowledgement]
    case .mutationSilence: [.createSilence]
    case .mutationSilenceExpire: [.expireSilence]
    case .follow: [.follow]
    case .unfollow: [.unfollow]
    case .session, .events: []
    }
  }

  /// The push operations answered by `PushRouter` (the three device writes and the two follow calls), in contract
  /// order.
  static let push: [MockOperation] = [.pairingRedeem, .deviceRegister, .deviceRemove, .follow, .unfollow]

  /// Whether this is a push write (served by `PushRouter`).
  var isPush: Bool { Self.push.contains(self) }

  /// The four mutations answered by `MutationRouter`, in contract order.
  static let mutations: [MockOperation] = [.acknowledge, .removeAcknowledgement, .createSilence, .expireSilence]

  /// Whether this is a mutation (served by `MutationRouter`).
  var isMutation: Bool { Self.mutations.contains(self) }
}
