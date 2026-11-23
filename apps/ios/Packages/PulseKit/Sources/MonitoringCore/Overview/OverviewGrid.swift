import Foundation
import PulseKit

/// Overview grouping. Stored in view preferences.
public enum GroupMode: String, Codable, Sendable, CaseIterable { case `class`, status, name }
/// Overview sort. `status` sorts worst first.
public enum SortMode: String, Codable, Sendable, CaseIterable { case `class`, status, name }

/// What a group header shows.
public enum GroupLabel: Sendable, Equatable {
  /// `class:<collectionClass>`; an unknown class shows as the generic host label.
  case collectionClass(OpenEnum<CollectionClass>)
  /// `status:<status>`.
  case status(TargetStatus)
  /// `name:<drilldownId>`: one group per host, labelled with the host name.
  case name(String)
}

/// One service under a host row.
public struct ServiceRow: Sendable, Equatable, Identifiable {
  /// `service.drilldownId`.
  public var id: String { service.drilldownId }
  /// The contract service.
  public let service: ServiceStatus
  /// `EffectiveStatus.of(service.statusEvidence)`.
  public let status: TargetStatus

  public init(service: ServiceStatus, status: TargetStatus) {
    self.service = service
    self.status = status
  }
}

/// One host row with its services nested.
public struct HostRow: Sendable, Equatable, Identifiable {
  /// `host.drilldownId`.
  public var id: String { host.drilldownId }
  /// The contract host (its `suppressed` carries the suppression class and rationale).
  public let host: HostStatus
  /// `EffectiveStatus.of(host.rollupEvidence)`.
  public let status: TargetStatus
  /// Services in server order for every sort mode; only hosts are sorted.
  public let services: [ServiceRow]

  public init(host: HostStatus, status: TargetStatus, services: [ServiceRow]) {
    self.host = host
    self.status = status
    self.services = services
  }
}

/// One Overview group. `id` is the collapse key (`class:…`, `status:…`, `name:…`), the only target-derived content
/// stored in view preferences.
public struct OverviewGroup: Sendable, Equatable, Identifiable {
  /// The collapse key.
  public let id: String
  /// What the group header shows.
  public let label: GroupLabel
  /// The group's hosts, in the selected sort order.
  public let hosts: [HostRow]

  public init(id: String, label: GroupLabel, hosts: [HostRow]) {
    self.id = id
    self.label = label
    self.hosts = hosts
  }
}

/// "N of M services <status>": why a host's roll-up differs from its own status. Monitoring renders the text.
public struct RollupReason: Sendable, Equatable {
  /// Unsuppressed services whose raw status equals the host's raw roll-up.
  public let contributing: Int
  /// Every service of the host.
  public let total: Int
  /// The host's raw `rollup`, resolved (unknown → `.unknown`).
  public let status: TargetStatus

  public init(contributing: Int, total: Int, status: TargetStatus) {
    self.contributing = contributing
    self.total = total
    self.status = status
  }
}

/// The Overview host grid: grouping, ordering and roll-up reasons, in the web's semantics.
public enum OverviewGrid {
  /// Worst first, suppressed after ok.
  public static let sortOrder: [TargetStatus] = [.critical, .warning, .unknown, .ok, .suppressed]

  /// Index of `status` in `sortOrder`. Total: every `TargetStatus` is present.
  public static func statusRank(_ status: TargetStatus) -> Int {
    switch status {
    case .critical: 0
    case .warning: 1
    case .unknown: 2
    case .ok: 3
    case .suppressed: 4
    }
  }

  /// Grouped, sorted host rows with services nested in server order. O(H log H + S).
  public static func groups(_ snapshot: OverviewSnapshotV2, groupBy: GroupMode, sortBy: SortMode) -> [OverviewGroup] {
    struct Entry {
      let index: Int
      let host: HostStatus
      let status: TargetStatus
      let rank: Int
    }
    struct Draft {
      let id: String
      let label: GroupLabel
      let order: Int
      let text: String
      var entries: [Entry]
    }

    var drafts: [Draft] = []
    var draftIndex: [String: Int] = [:]
    for (index, host) in snapshot.hosts.enumerated() {
      let status = EffectiveStatus.of(host.rollupEvidence)
      let rank = statusRank(status)
      let entry = Entry(index: index, host: host, status: status, rank: rank)
      let id: String
      let label: GroupLabel
      let order: Int
      let text: String
      switch groupBy {
      case .class:
        let raw = host.collectionClass.rawValue
        id = "class:" + raw
        label = .collectionClass(host.collectionClass)
        order = raw == CollectionClass.excluded.rawValue ? 1 : 0
        text = raw
      case .status:
        id = "status:" + status.rawValue
        label = .status(status)
        order = rank
        text = ""
      case .name:
        id = "name:" + host.drilldownId
        label = .name(host.name)
        order = 0
        text = host.name
      }
      if let existing = draftIndex[id] {
        drafts[existing].entries.append(entry)
      } else {
        draftIndex[id] = drafts.count
        drafts.append(Draft(id: id, label: label, order: order, text: text, entries: [entry]))
      }
    }

    drafts.sort { a, b in
      if a.order != b.order { return a.order < b.order }
      let text = TextOrdering.compare(a.text, b.text)
      if text != .orderedSame { return text == .orderedAscending }
      return TextOrdering.codeUnitCompare(a.id, b.id) == .orderedAscending
    }

    func byName(_ a: Entry, _ b: Entry) -> ComparisonResult {
      let name = TextOrdering.compare(a.host.name, b.host.name)
      if name != .orderedSame { return name }
      return TextOrdering.codeUnitCompare(a.host.drilldownId, b.host.drilldownId)
    }
    func byRank(_ a: Entry, _ b: Entry) -> ComparisonResult {
      a.rank == b.rank ? .orderedSame : (a.rank < b.rank ? .orderedAscending : .orderedDescending)
    }
    func compare(_ a: Entry, _ b: Entry) -> ComparisonResult {
      switch sortBy {
      case .class:
        let cls = TextOrdering.compare(a.host.collectionClass.rawValue, b.host.collectionClass.rawValue)
        if cls != .orderedSame { return cls }
        let rank = byRank(a, b)
        return rank != .orderedSame ? rank : byName(a, b)
      case .status:
        let rank = byRank(a, b)
        return rank != .orderedSame ? rank : byName(a, b)
      case .name:
        return byName(a, b)
      }
    }

    return drafts.map { draft in
      let sorted = draft.entries.sorted { a, b in
        let order = compare(a, b)
        return order == .orderedSame ? a.index < b.index : order == .orderedAscending
      }
      let hosts = sorted.map { entry in
        HostRow(host: entry.host, status: entry.status, services: entry.host.services.map {
          ServiceRow(service: $0, status: EffectiveStatus.of($0.statusEvidence))
        })
      }
      return OverviewGroup(id: draft.id, label: draft.label, hosts: hosts)
    }
  }

  /// Why a host's raw roll-up differs from its own raw status; `nil` for suppressed hosts, ok or suppressed
  /// roll-ups, equal statuses, or when no unsuppressed service carries the roll-up status.
  public static func rollupReason(_ host: HostStatus) -> RollupReason? {
    guard host.suppressed == nil else { return nil }
    let rollup = host.rollup.rawValue
    guard rollup != TargetStatus.ok.rawValue, rollup != TargetStatus.suppressed.rawValue,
          host.status.rawValue != rollup else { return nil }
    let contributing = host.services.count { $0.suppressed == nil && $0.status.rawValue == rollup }
    guard contributing > 0 else { return nil }
    return RollupReason(contributing: contributing, total: host.services.count, status: host.rollup.resolved)
  }
}

/// The pure part of the Overview view-preference validation: collapsed group ids.
public enum OverviewPreferencesModel {
  /// Validates a stored collapsed-id list, rejecting it whole (never truncating). `nil` means the caller discards
  /// the stored value and uses the empty set. Rejects more than `maxCount` entries, or any id that is empty or
  /// longer than `maxLength` UTF-16 code units. Duplicates are dropped.
  public static func validCollapsedIDs(_ raw: [String], maxCount: Int = 256, maxLength: Int = 512) -> Set<String>? {
    guard raw.count <= maxCount else { return nil }
    for id in raw {
      let length = id.utf16.count
      if length == 0 || length > maxLength { return nil }
    }
    return Set(raw)
  }

  /// Drops ids not in `groups`. Returns a set equal to `collapsed` when nothing is dropped, so the caller can skip
  /// a write. Empty `groups` give the empty set.
  public static func reconcile(collapsed: Set<String>, groups: [OverviewGroup]) -> Set<String> {
    collapsed.intersection(groups.map(\.id))
  }
}
