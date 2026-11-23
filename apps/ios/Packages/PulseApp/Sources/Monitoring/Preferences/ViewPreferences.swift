import ConnectionStore
import Foundation
import MonitoringCore

/// Overview grouping, sort and per-server collapsed groups, kept in `UserDefaults`.
///
/// Values are stored as JSON `Data`. Any value that does not decode, or that fails validation, is treated as "no
/// preference": the key is removed and the default is returned. Nothing here throws, traps or logs (a stored value
/// may contain drilldown ids). Concurrency: `@MainActor`.
@MainActor
public final class ViewPreferences {
  /// The stored overview choice; defaults `groupBy: .class, sortBy: .status`.
  public struct Overview: Codable, Sendable, Equatable {
    /// Stored format version, `1`.
    public var formatVersion: Int
    /// Overview grouping (web `groupBy`).
    public var groupBy: GroupMode
    /// Overview sort (web `sortBy`).
    public var sortBy: SortMode

    public init(formatVersion: Int, groupBy: GroupMode, sortBy: SortMode) {
      self.formatVersion = formatVersion
      self.groupBy = groupBy
      self.sortBy = sortBy
    }

    /// The value used when nothing valid is stored.
    public static let defaults = Overview(formatVersion: 1, groupBy: .class, sortBy: .status)
  }

  /// The global overview key.
  public nonisolated static let overviewKey = "monitoring.overview.v1"
  /// The collapsed-groups key for `server` (the server id's uppercase UUID string).
  public nonisolated static func collapsedKey(_ server: ServerID) -> String {
    "monitoring.overview.collapsed.v1." + server.description
  }
  /// At most 256 ids of at most 512 UTF-16 code units each.
  public nonisolated static let maxCollapsedIDs = 256, maxIDLength = 512

  private let defaults: UserDefaults

  /// Reads and writes `defaults`.
  public init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
  }

  /// The stored overview choice; invalid or missing values read as the defaults. Writes force `formatVersion` 1.
  public var overview: Overview {
    get {
      guard let data = defaults.data(forKey: Self.overviewKey) else {
        if defaults.object(forKey: Self.overviewKey) != nil { defaults.removeObject(forKey: Self.overviewKey) }
        return .defaults
      }
      guard let value = try? JSONDecoder().decode(Overview.self, from: data), value.formatVersion == 1 else {
        defaults.removeObject(forKey: Self.overviewKey)
        return .defaults
      }
      return value
    }
    set {
      var value = newValue
      value.formatVersion = 1
      guard let data = try? Self.encoder.encode(value) else { return }
      defaults.set(data, forKey: Self.overviewKey)
    }
  }

  /// The collapsed group ids for `server`. A stored list that is undecodable, too long, or holds an empty or
  /// over-long id is rejected whole: the key is removed and the empty set returned.
  public func collapsed(for server: ServerID) -> Set<String> {
    let key = Self.collapsedKey(server)
    guard let stored = defaults.object(forKey: key) else { return [] }
    guard let data = stored as? Data,
          let raw = try? JSONDecoder().decode([String].self, from: data),
          let ids = Self.validate(raw) else {
      defaults.removeObject(forKey: key)
      return []
    }
    return ids
  }

  /// Stores `ids` for `server` as a sorted array. An empty set removes the key; a set that fails validation is not
  /// written and the stored value is left as it was.
  public func setCollapsed(_ ids: Set<String>, for server: ServerID) {
    guard let valid = Self.validate(Array(ids)) else { return }
    write(valid, for: server)
  }

  /// Drops ids not in `existing`, writing only when something was dropped.
  public func reconcile(server: ServerID, existing: Set<String>) {
    let stored = collapsed(for: server)
    let kept = stored.intersection(existing)
    guard kept != stored else { return }
    write(kept, for: server)
  }

  private func write(_ ids: Set<String>, for server: ServerID) {
    let key = Self.collapsedKey(server)
    guard !ids.isEmpty else {
      defaults.removeObject(forKey: key)
      return
    }
    guard let data = try? Self.encoder.encode(ids.sorted()) else { return }
    defaults.set(data, forKey: key)
  }

  private static func validate(_ raw: [String]) -> Set<String>? {
    OverviewPreferencesModel.validCollapsedIDs(raw, maxCount: maxCollapsedIDs, maxLength: maxIDLength)
  }

  private static var encoder: JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return encoder
  }
}
