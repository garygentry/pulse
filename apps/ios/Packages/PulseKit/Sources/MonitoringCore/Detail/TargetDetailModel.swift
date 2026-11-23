import Foundation
import PulseKit

/// One live signal row.
public struct SignalRow: Sendable, Equatable, Identifiable {
  /// `signal.id`.
  public var id: String { signalID }
  /// `signal.label`.
  public let label: String
  /// The signal's value. Kept for a stale signal (shown with its marker); `nil` for a JSON null, a non-finite
  /// number, or a part that is unavailable or not configured.
  public let value: JSONScalar?
  /// `signal.unit`, as received.
  public let unit: OpenEnum<MetricUnit>
  /// The signal's freshness, as a part state.
  public let part: PartState
  let signalID: String

  public init(id: String, label: String, value: JSONScalar?, unit: OpenEnum<MetricUnit>, part: PartState) {
    self.signalID = id
    self.label = label
    self.value = value
    self.unit = unit
    self.part = part
  }
}

/// One recent check row.
public struct CheckRow: Sendable, Equatable, Identifiable {
  /// `"<endpoint>|<observedAt epoch seconds>"`, or `"<endpoint>|"` when the time is unknown.
  public var id: String { "\(endpoint)|\(observedAt.map { "\($0.timeIntervalSince1970)" } ?? "")" }
  /// The check endpoint key.
  public let endpoint: String
  /// `nil` (no result yet) is shown as unknown, never success.
  public let success: Bool?
  /// When the check ran; `nil` when unknown.
  public let observedAt: Date?
  /// The check duration in milliseconds; `nil` when unknown.
  public let durationMs: Double?
  /// The owning service when the timeline index names one other than the detail's own target, else `nil`.
  public let owner: TargetKey?

  public init(endpoint: String, success: Bool?, observedAt: Date?, durationMs: Double?, owner: TargetKey?) {
    self.endpoint = endpoint
    self.success = success
    self.observedAt = observedAt
    self.durationMs = durationMs
    self.owner = owner
  }
}

/// Everything target detail shows apart from chart data.
public struct TargetDetailModel: Sendable, Equatable {
  /// Whether the target is in current data.
  public enum Presence: Sendable, Equatable {
    /// In the current overview or estate.
    case present
    /// Not in the current overview or estate. `lastSeen` from memory, or `nil` for a link with nothing known.
    case notInEstate(lastSeen: TargetFacts?)
  }
  /// The target the detail was opened for.
  public let key: TargetKey
  /// Whether the target is in current data.
  public let presence: Presence
  /// `EffectiveStatus.of` the overview evidence; `.unknown` when absent.
  public let status: TargetStatus
  /// The evidence's availability as a part state.
  public let evidence: PartState
  /// The overview suppression, else the estate's; shown as suppressed, never OK.
  public let suppression: OverviewSuppression?
  /// `HostStatus.live` / `ServiceStatus.live`; `nil` is unknown.
  public let live: Bool?
  /// Live signals for this target, server order.
  public let signals: [SignalRow]
  /// The overview signal list reached its contract cap.
  public let signalsMayBeIncomplete: Bool
  /// Active alerts on this target, server order.
  public let alerts: [OverviewAlertSummary]
  /// The target's active-alert list reached its contract cap.
  public let alertsMayBeIncomplete: Bool
  /// Recent checks, server order.
  public let checks: [CheckRow]
  /// The check list reached its contract cap.
  public let checksMayBeIncomplete: Bool
  /// The remembered facts, for a target not in current data.
  public let facts: TargetFacts?
  /// Charts listed by the timeline index for this target.
  public let charts: [ChartSpec]
  /// Grafana and ingress links.
  public let links: [ExternalLink]
  /// A host's services.
  public let children: [TargetKey]
  /// A service's host.
  public let parent: TargetKey?
}

extension TargetDetailModel {
  /// Assembles every section from current values; `nil` values mean "not loaded".
  ///
  /// The target is looked up by drilldown id only (never parsed). It is `.present` when found in `overview` or
  /// `estate`; otherwise `.notInEstate(lastSeen: memory)` and every section is built from `memory`'s facts. With
  /// neither, sections are empty and the status is `.unknown`. A target only the estate declares reads `.unknown`.
  public static func build(key: TargetKey, overview: OverviewSnapshotV2?, overviewPart: PartState,
                           estate: EstatePayload?, timeline: TimelinePayload?, memory: TargetFacts?) -> TargetDetailModel {
    let current = Sources(key: key, overview: overview, estate: estate)
    let present = current.isFound
    let memory = memory?.key == key ? memory : nil
    let sources = present ? current : Sources(memory: memory, overview: overview, estate: estate)
    let known = present || memory != nil

    let evidence: TargetStatusEvidence? = sources.overviewHost?.rollupEvidence ?? sources.overviewService?.statusEvidence
    let status = evidence.map(EffectiveStatus.of) ?? .unknown
    let evidencePart = evidence.map { PartState($0.availability) } ?? .unavailable(lastGoodAt: nil, message: nil)

    let overviewSuppression = sources.overviewHost?.suppressed ?? sources.overviewService?.suppressed
    let estateSuppression = (sources.estateHost?.suppressed ?? sources.estateService?.suppressed)
      .map { OverviewSuppression(class: $0.class.rawValue, rationale: $0.rationale) }

    let allSignals = overview?.signals ?? []
    let signals = known ? allSignals.filter { signal in
      signal.target.id == key.id && TargetKey(signal.target)?.kind == key.kind
    }.map(signalRow) : []

    let alerts = sources.overviewHost?.activeAlerts ?? sources.overviewService?.activeAlerts ?? []
    let rawChecks = sources.overviewHost?.checks ?? sources.overviewService?.checks ?? []
    let owners = endpointOwners(timeline)
    let checks = rawChecks.map { check in
      let owner = owners[check.endpoint].flatMap { $0 == key ? nil : $0 }
      return CheckRow(endpoint: check.endpoint, success: check.success, observedAt: check.lastEvaluatedAt.date,
                      durationMs: check.responseTimeMs, owner: owner)
    }

    return TargetDetailModel(
      key: key,
      presence: present ? .present : .notInEstate(lastSeen: memory),
      status: status,
      evidence: evidencePart,
      suppression: overviewSuppression ?? estateSuppression,
      live: sources.overviewHost?.live ?? sources.overviewService?.live,
      signals: signals,
      signalsMayBeIncomplete: ListCompleteness.mayBeIncomplete(count: allSignals.count, cap: ContractLimits.signals),
      alerts: alerts,
      alertsMayBeIncomplete: ListCompleteness.mayBeIncomplete(count: alerts.count,
                                                              cap: ContractLimits.targetActiveAlerts),
      checks: checks,
      checksMayBeIncomplete: ListCompleteness.mayBeIncomplete(count: rawChecks.count, cap: ContractLimits.targetChecks),
      facts: present ? nil : memory,
      charts: known ? ChartSpecs.forTarget(key, timeline: timeline) : [],
      links: links(sources),
      children: key.kind == .host ? children(sources, estate: present ? estate : nil) : [],
      parent: key.kind == .service ? parent(sources, estate: present ? estate : nil) : nil)
  }

  /// `overviewPart` defaulted from `overview?.sources.metrics`, unavailable with no overview.
  public static func build(key: TargetKey, overview: OverviewSnapshotV2?, estate: EstatePayload?,
                           timeline: TimelinePayload?, memory: TargetFacts?) -> TargetDetailModel {
    let part = overview.map { PartState(compat: $0.sources.metrics) } ?? .unavailable(lastGoodAt: nil, message: nil)
    return build(key: key, overview: overview, overviewPart: part, estate: estate, timeline: timeline, memory: memory)
  }

  // MARK: Sections

  private static func signalRow(_ signal: LiveSignal) -> SignalRow {
    let part = PartState(signal.availability)
    let value: JSONScalar?
    switch (part, signal.value) {
    case (.unavailable, _), (.notConfigured, _), (_, .null): value = nil
    case (_, .number(let number)) where !number.isFinite: value = nil
    default: value = signal.value
    }
    return SignalRow(id: signal.id, label: signal.label, value: value, unit: signal.unit, part: part)
  }

  /// Endpoint id → parent service from the timeline index (first entry per endpoint wins).
  private static func endpointOwners(_ timeline: TimelinePayload?) -> [String: TargetKey] {
    var owners: [String: TargetKey] = [:]
    var seen = Set<String>()
    for entry in timeline?.targets ?? [] where entry.target.kind.known == .endpoint {
      guard seen.insert(entry.target.id).inserted else { continue }
      if let parent = entry.parent, parent.kind.known == .service {
        owners[entry.target.id] = TargetKey(kind: .service, id: parent.id)
      }
    }
    return owners
  }

  private static func links(_ sources: Sources) -> [ExternalLink] {
    var links: [ExternalLink] = []
    if let raw = sources.overviewHost?.grafana?.url ?? sources.overviewService?.grafana?.url, !raw.isEmpty {
      links.append(ExternalLink(kind: .grafana, url: ExternalLinkPolicy.openable(raw)))
    }
    if let raw = sources.overviewService?.ingressUrl ?? sources.estateService?.ingressUrl, !raw.isEmpty {
      links.append(ExternalLink(kind: .ingress, url: ExternalLinkPolicy.openable(raw)))
    }
    return links
  }

  /// Overview services in order, then estate services on the host (by name) not already listed, model order.
  private static func children(_ sources: Sources, estate: EstatePayload?) -> [TargetKey] {
    var seen = Set<String>()
    var keys: [TargetKey] = []
    for service in sources.overviewHost?.services ?? [] where seen.insert(service.drilldownId).inserted {
      keys.append(TargetKey(kind: .service, id: service.drilldownId))
    }
    guard let name = sources.overviewHost?.name ?? sources.estateHost?.name else { return keys }
    for service in estate?.estate.services ?? [] where service.host == name {
      if seen.insert(service.drilldownId).inserted { keys.append(TargetKey(kind: .service, id: service.drilldownId)) }
    }
    return keys
  }

  /// The overview host containing the service, else the estate host named by the service, else `nil`.
  private static func parent(_ sources: Sources, estate: EstatePayload?) -> TargetKey? {
    if let host = sources.containingHost { return TargetKey(kind: .host, id: host.drilldownId) }
    guard let name = sources.estateService?.host ?? sources.overviewService?.host,
          let host = estate?.estate.hosts.first(where: { $0.name == name }) else { return nil }
    return TargetKey(kind: .host, id: host.drilldownId)
  }

  /// The rows a detail is built from: current data, or remembered facts.
  private struct Sources {
    var overviewHost: HostStatus?
    var overviewService: ServiceStatus?
    var containingHost: HostStatus?
    var estateHost: EstateHost?
    var estateService: EstateService?

    var isFound: Bool { overviewHost != nil || overviewService != nil || estateHost != nil || estateService != nil }

    init(key: TargetKey, overview: OverviewSnapshotV2?, estate: EstatePayload?) {
      switch key.kind {
      case .host:
        overviewHost = overview?.hosts.first { $0.drilldownId == key.id }
        estateHost = estate?.estate.hosts.first { $0.drilldownId == key.id }
      case .service:
        if let found = TargetLookup.overviewService(key.id, in: overview) {
          overviewService = found.service
          containingHost = found.host
        }
        estateService = estate?.estate.services.first { $0.drilldownId == key.id }
      }
    }

    /// Remembered rows; a remembered service's host is looked up in the current overview when still there.
    init(memory: TargetFacts?, overview: OverviewSnapshotV2?, estate: EstatePayload?) {
      overviewHost = memory?.overviewHost
      overviewService = memory?.overviewService
      estateHost = memory?.estateHost
      estateService = memory?.estateService
      if let service = overviewService {
        containingHost = overview?.hosts.first { host in host.services.contains { $0.drilldownId == service.drilldownId } }
      }
    }
  }
}

/// Target detail helpers the screens call directly.
public enum TargetDetailFacts {
  /// The estate-side live badge: suppressed → suppressed; no live row or a non-current one → unknown; else the
  /// live health. Never ok without a current live row.
  public static func estateLive(key: TargetKey, estate: EstatePayload?) -> EstateLiveStatus {
    guard let estate else { return EstateLiveStatus(suppressed: false, live: nil) }
    let suppressed: Bool = switch key.kind {
    case .host: estate.estate.hosts.first { $0.drilldownId == key.id }?.suppressed != nil
    case .service: estate.estate.services.first { $0.drilldownId == key.id }?.suppressed != nil
    }
    let live = estate.liveTargets.first { $0.target.id == key.id && TargetKey($0.target)?.kind == key.kind }
    return EstateLiveStatus(suppressed: suppressed, live: live)
  }

  /// The firing-list filter for this target (host and service ids are already canonical refs).
  public static func alertsFilter(_ key: TargetKey) -> FacetSelection {
    FacetSelection(values: [.hostService: [key.id]])
  }
}
