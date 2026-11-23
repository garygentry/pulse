import Foundation
import PulseKit

/// The web's lane key `"<kind>:<id>"`, for example `"host:host:web01"`.
public struct LaneKey: Sendable, Hashable, CustomStringConvertible {
  /// The `"<kind>:<id>"` string.
  public let raw: String

  /// The key for `ref`: its raw kind, a colon and its id.
  public init(_ ref: TargetRef) {
    raw = "\(ref.kind.rawValue):\(ref.id)"
  }

  /// `raw`.
  public var description: String { raw }
}

/// One Timeline lane: a host or a service.
public struct LaneNode: Sendable, Equatable, Identifiable {
  /// `LaneKey(target)`.
  public var id: LaneKey { LaneKey(target) }
  /// The lane's target (host or service).
  public let target: TargetRef
  /// The display label.
  public let label: String
  /// Owning host name for services; `nil` for hosts.
  public let hostName: String?
  /// The target name.
  public let name: String
  /// Check endpoint keys whose index parent is this service and that the index lists as addressable, code-unit
  /// sorted. Always empty for hosts.
  public let endpoints: [String]
  /// Known query ids the index advertises for this target, in index order, deduplicated.
  public let queryIds: [QueryID]
  /// Known ranges the index advertises for this target, in index order, deduplicated.
  public let ranges: [RangeID]
  /// The raw Grafana link; opened only after the external-link policy accepts it.
  public let grafanaURL: String?
  /// Child service lanes (hosts only).
  public let children: [LaneNode]
  /// Quiet time on this lane reads suppressed, never OK.
  public let suppressed: Bool
  /// The effective status of the overview evidence for this target.
  public let status: TargetStatus
}

/// The lane hierarchy. `build` returns hosts in model order; the rendered tree is `ProblemOrder.apply`'s output.
public struct LaneTree: Sendable, Equatable {
  /// Host lanes.
  public let hosts: [LaneNode]
  /// DNS-domain checks, deduplicated by endpoint, in index order. Not tappable.
  public let domains: [TimelineDomain]

  init(hosts: [LaneNode], domains: [TimelineDomain]) {
    self.hosts = hosts
    self.domains = domains
  }
}

extension LaneTree {
  /// Builds the hierarchy in model order from the overview (structure) and the timeline index (applicability).
  ///
  /// Duplicate host and service keys are skipped (first wins). A host is suppressed when it carries a suppression or
  /// its class is `excluded`; its services inherit that. Query ids and ranges keep known values only, deduplicated,
  /// in index order. Service endpoints are the index's endpoint targets parented by the service and listed in
  /// `checkHistory.endpoints`. With no index, query ids, ranges, endpoints and domains are empty.
  public static func build(overview: OverviewSnapshotV2, timeline: TimelinePayload?) -> LaneTree {
    let targets = timeline?.targets ?? []
    var byKey: [LaneKey: TimelineTarget] = [:]
    for target in targets { byKey[LaneKey(target.target)] = target }
    let addressable = Set(timeline?.checkHistory.endpoints ?? [])
    var endpointsByService: [String: Set<String>] = [:]
    for target in targets {
      guard target.target.kind.known == .endpoint, let parent = target.parent, parent.kind.known == .service,
            addressable.contains(target.target.id) else { continue }
      endpointsByService[parent.id, default: []].insert(target.target.id)
    }

    func applicability(_ ref: TargetRef) -> (queryIds: [QueryID], ranges: [RangeID]) {
      guard let entry = byKey[LaneKey(ref)] else { return ([], []) }
      return (knownDeduped(entry.queryIds), knownDeduped(entry.ranges))
    }

    var seen = Set<LaneKey>()
    var hosts: [LaneNode] = []
    for host in overview.hosts {
      let hostRef = TargetRef(id: host.drilldownId, kind: .known(.host))
      guard seen.insert(LaneKey(hostRef)).inserted else { continue }
      let hostSuppressed = host.suppressed != nil || host.collectionClass.known == .excluded
      var children: [LaneNode] = []
      for service in host.services {
        let serviceRef = TargetRef(id: service.drilldownId, kind: .known(.service))
        guard seen.insert(LaneKey(serviceRef)).inserted else { continue }
        let endpoints = (endpointsByService[service.drilldownId] ?? []).sorted(by: CodeUnitOrder.less)
        let applies = applicability(serviceRef)
        children.append(LaneNode(
          target: serviceRef, label: service.name, hostName: service.host, name: service.name, endpoints: endpoints,
          queryIds: applies.queryIds, ranges: applies.ranges, grafanaURL: service.grafana?.url, children: [],
          suppressed: hostSuppressed || service.suppressed != nil, status: EffectiveStatus.of(service.statusEvidence)))
      }
      let applies = applicability(hostRef)
      hosts.append(LaneNode(
        target: hostRef, label: host.name, hostName: nil, name: host.name, endpoints: [],
        queryIds: applies.queryIds, ranges: applies.ranges, grafanaURL: host.grafana?.url, children: children,
        suppressed: hostSuppressed, status: EffectiveStatus.of(host.rollupEvidence)))
    }

    var domains: [TimelineDomain] = []
    var seenEndpoints = Set<String>()
    for domain in timeline?.domains ?? [] where seenEndpoints.insert(domain.endpoint).inserted {
      domains.append(domain)
    }
    return LaneTree(hosts: hosts, domains: domains)
  }

  /// The host or service node for `ref`; `nil` for endpoint and unknown kinds and for targets not in the tree.
  public func node(for ref: TargetRef) -> LaneNode? {
    guard let kind = ref.kind.known, kind != .endpoint else { return nil }
    let key = LaneKey(ref)
    for host in hosts {
      if host.id == key { return host }
      if let child = host.children.first(where: { $0.id == key }) { return child }
    }
    return nil
  }

  /// `LaneKey` → node for every host and service (first occurrence wins). Build once for repeated lookups.
  public func index() -> [LaneKey: LaneNode] {
    var map: [LaneKey: LaneNode] = [:]
    for host in hosts {
      if map[host.id] == nil { map[host.id] = host }
      for child in host.children where map[child.id] == nil { map[child.id] = child }
    }
    return map
  }

  /// The lane's tap destination: the target detail of its host or service. Domains are never lanes here.
  public static func destination(_ node: LaneNode) -> TargetKey {
    TargetKey(kind: node.target.kind.known == .service ? .service : .host, id: node.target.id)
  }

  /// `index()` lookup that also rejects endpoint and unknown kinds, as `node(for:)` does.
  static func lookup(_ ref: TargetRef, in index: [LaneKey: LaneNode]) -> LaneNode? {
    guard let kind = ref.kind.known, kind != .endpoint else { return nil }
    return index[LaneKey(ref)]
  }

  private static func knownDeduped<T>(_ values: [OpenEnum<T>]) -> [T] {
    var seen = Set<T>()
    var out: [T] = []
    for value in values {
      guard let known = value.known, seen.insert(known).inserted else { continue }
      out.append(known)
    }
    return out
  }
}
