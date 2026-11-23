import Foundation
import PulseKit

/// One host of the Inventory tree.
public struct InventoryHostRow: Sendable, Equatable, Identifiable {
  /// `host.drilldownId`.
  public var id: String { host.drilldownId }
  /// The contract estate host.
  public let host: EstateHost
  /// The coverage status: `EffectiveStatus.estate(base: coverage.baseStatus, stale:)`.
  public let status: TargetStatus
  /// The host's coverage classification.
  public let coverage: CoverageClassification
  /// The live badge.
  public let live: EstateLiveStatus
  /// The host's services, after search.
  public let services: [InventoryServiceRow]
  /// `true` when the host matched the search itself, not only through a service.
  public let matchedSelf: Bool
}

/// One service under an Inventory host.
public struct InventoryServiceRow: Sendable, Equatable, Identifiable {
  /// `service.drilldownId`.
  public var id: String { service.drilldownId }
  /// The contract estate service.
  public let service: EstateService
  /// The coverage status, as for hosts.
  public let status: TargetStatus
  /// The service's coverage classification.
  public let coverage: CoverageClassification
  /// The live badge.
  public let live: EstateLiveStatus
}

/// One collection-class group of the tree.
public struct InventoryClassGroup: Sendable, Equatable, Identifiable {
  /// `"group:<raw class>"`.
  public let id: String
  /// An unknown class keeps its raw value and renders as the generic host label.
  public let collectionClass: OpenEnum<CollectionClass>
  public let hosts: [InventoryHostRow]
}

/// Everything the Inventory tab renders apart from the relationship sections.
public struct InventoryModel: Sendable, Equatable {
  public let groups: [InventoryClassGroup]
  /// Services whose `host` names no declared host, search-filtered, model order.
  public let orphans: [EstateService]
  /// `estate.hosts.count` (the `ContentState.decide` total).
  public let totalHosts: Int
  /// Rows shown (hosts across all groups).
  public let visibleHosts: Int
  /// `PartState(coverage.availability)` when a value exists, else `.unavailable(lastGoodAt:message:)`.
  public let coveragePart: PartState
}

/// The Inventory tree: hosts grouped by collection class, with services, coverage and live badges.
public enum InventoryTree {
  /// The known collection classes in tree order.
  static let classOrder: [CollectionClass] = [.managedLinux, .hypervisorAPI, .nasAPI, .probeOnly, .excluded]

  /// The tree. `search == ""` builds every host.
  ///
  /// Known class groups come first in tree order, then one group per unknown class in first-seen order; empty
  /// groups are omitted. Hosts and services are sorted by name in code-unit order. Coverage precedence is
  /// suppressed → gap → covered → unknown, and every entity is unknown when the coverage value is absent. A host
  /// or service with no live row reads unknown.
  public static func model(_ payload: EstatePayload, search: String) -> InventoryModel {
    let estate = payload.estate
    let filtered = EstateSearch.filter(estate, query: search)
    let matched = filtered.matchedIDs
    let index = CoverageIndex(payload.coverage.value)
    let stale = staleness(payload.coverage) != nil

    var liveByID: [String: EstateTargetState] = [:]
    for target in payload.liveTargets where liveByID[target.target.id] == nil {
      liveByID[target.target.id] = target
    }

    var servicesByHost: [String: [EstateService]] = [:]
    var keptServices: [EstateService] = []
    for service in estate.services where matched == nil || matched?.contains(service.drilldownId) == true {
      servicesByHost[service.host, default: []].append(service)
      keptServices.append(service)
    }

    var hostsByClass: [String: [EstateHost]] = [:]
    var unknownClasses: [String] = []
    for host in estate.hosts {
      let kept = matched == nil || matched?.contains(host.drilldownId) == true || servicesByHost[host.name] != nil
      guard kept else { continue }
      let raw = host.collectionClass.rawValue
      if host.collectionClass.known == nil, hostsByClass[raw] == nil { unknownClasses.append(raw) }
      hostsByClass[raw, default: []].append(host)
    }

    let needle = EstateSearch.normalise(search)
    let classes = classOrder.map(\.rawValue) + unknownClasses
    var groups: [InventoryClassGroup] = []
    for raw in classes {
      guard let hosts = hostsByClass[raw], !hosts.isEmpty else { continue }
      let rows = sortedByName(hosts, name: \.name).map { host in
        let services = sortedByName(servicesByHost[host.name] ?? [], name: \.name).map { service in
          let coverage = index.classify("service", "\(service.host)/\(service.name)")
          return InventoryServiceRow(
            service: service,
            status: EffectiveStatus.estate(base: coverage.baseStatus, stale: stale),
            coverage: coverage,
            live: EstateLiveStatus(suppressed: service.suppressed != nil, live: liveByID[service.drilldownId]))
        }
        let coverage = index.classify("host", host.name)
        return InventoryHostRow(
          host: host,
          status: EffectiveStatus.estate(base: coverage.baseStatus, stale: stale),
          coverage: coverage,
          live: EstateLiveStatus(suppressed: host.suppressed != nil, live: liveByID[host.drilldownId]),
          services: services,
          matchedSelf: EstateSearch.hostMatchesSelf(host, needle: needle))
      }
      groups.append(InventoryClassGroup(id: "group:\(raw)", collectionClass: OpenEnum(rawValue: raw), hosts: rows))
    }

    let declaredNames = Set(estate.hosts.map(\.name))
    let orphans = keptServices.filter { !declaredNames.contains($0.host) }
    let availability = payload.coverage.availability
    let coveragePart: PartState = payload.coverage.value == nil
      ? .unavailable(lastGoodAt: availability.lastGoodAt?.date, message: availability.message)
      : PartState(availability)
    return InventoryModel(groups: groups, orphans: orphans, totalHosts: estate.hosts.count,
                          visibleHosts: groups.reduce(0) { $0 + $1.hosts.count }, coveragePart: coveragePart)
  }

  /// Flat host rows in tree order (groups concatenated).
  public static func rows(_ payload: EstatePayload, search: String) -> [InventoryHostRow] {
    model(payload, search: search).groups.flatMap(\.hosts)
  }

  /// The badge copy key: a covered entity reads by its staleness while coverage is not current.
  public static func label(_ classification: CoverageClassification, staleness: CoverageStaleness?) -> CoverageLabelKey {
    guard let staleness, classification == .covered else {
      switch classification {
      case .covered: return .covered
      case .gap: return .gap
      case .suppressed: return .suppressed
      case .unknown: return .unknown
      }
    }
    switch staleness {
    case .stale: return .staleCoverage
    case .unavailable: return .noCoverage
    case .notConfigured: return .coverageOff
    }
  }

  /// `nil` when the value is absent or the state is current; unknown states resolve to `.unavailable`.
  public static func staleness(_ coverage: AvailabilitySection<CoverageReport>) -> CoverageStaleness? {
    guard coverage.value != nil else { return nil }
    return CoverageStaleness(coverage.availability.state)
  }

  /// The classification of one entity, keyed `"<kind>|<name>"` (a service's name is `<host>/<name>`).
  static func classify(kind: String, name: String, in coverage: AvailabilitySection<CoverageReport>) -> CoverageClassification {
    CoverageIndex(coverage.value).classify(kind, name)
  }

  /// Name sort in code-unit order, keeping the input order for equal names.
  private static func sortedByName<T>(_ items: [T], name: KeyPath<T, String>) -> [T] {
    items.enumerated().sorted { lhs, rhs in
      let a = lhs.element[keyPath: name], b = rhs.element[keyPath: name]
      if CodeUnitOrder.less(a, b) { return true }
      if CodeUnitOrder.less(b, a) { return false }
      return lhs.offset < rhs.offset
    }.map(\.element)
  }
}

/// Per-bucket entity keys (`<kind>|<name>`), built once per payload. `nil` buckets mean the value is absent.
struct CoverageIndex {
  private let suppressed: Set<String>
  private let gaps: Set<String>
  private let covered: Set<String>
  private let present: Bool

  init(_ report: CoverageReport?) {
    func keys(_ entries: [CoverageEntry]) -> Set<String> { Set(entries.map { "\($0.kind.rawValue)|\($0.name)" }) }
    suppressed = keys(report?.suppressed ?? [])
    gaps = keys(report?.gaps ?? [])
    covered = keys(report?.covered ?? [])
    present = report != nil
  }

  func classify(_ kind: String, _ name: String) -> CoverageClassification {
    guard present else { return .unknown }
    let key = "\(kind)|\(name)"
    if suppressed.contains(key) { return .suppressed }
    if gaps.contains(key) { return .gap }
    if covered.contains(key) { return .covered }
    return .unknown
  }
}
