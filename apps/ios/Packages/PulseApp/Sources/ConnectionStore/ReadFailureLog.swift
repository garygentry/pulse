import Foundation
import Observation
import PulseKit

// MARK: - ReadFailureLog

/// The last read failure per source for the active server. In memory only, never persisted; cleared when the active
/// server changes.
///
/// Concurrency: `@MainActor @Observable`. Diagnostics observes `latest`. Nothing here can fail or throw: every misuse
/// is a silent no-op, because the log is diagnostic.
@MainActor @Observable
public final class ReadFailureLog {
  /// Where a failed read came from.
  public enum Source: Hashable, Sendable {
    case view(ViewKind)
    /// A query id raw value, `"alerts"` or `"checks"`.
    case history(String)

    /// `"view.<viewKind>"` or `"history.<key>"`. A stable id, used for the Diagnostics row identifier and for ordering
    /// ties. Never user data.
    public var key: String {
      switch self {
      case .view(let view): "view.\(view.rawValue)"
      case .history(let key): "history.\(key)"
      }
    }
  }

  /// One recorded failure.
  public struct Entry: Sendable, Equatable {
    public let source: Source
    /// A stable screen id (`overview`, `alerts.firing`, `alertDetail`, `targetDetail`, `timeline`, …), never user data.
    public let screen: String
    public let error: PulseError
    /// Wall-clock time of the failure, supplied by the caller.
    public let at: Date

    public init(source: Source, screen: String, error: PulseError, at: Date) {
      self.source = source
      self.screen = screen
      self.error = error
      self.at = at
    }
  }

  /// Maximum retained sources. The real set is small; the cap bounds memory against a caller bug.
  public static let capacity = 32

  /// The latest entry per source.
  public private(set) var latest: [Source: Entry] = [:]

  /// The server entries belong to; set only by `ConnectionStore`.
  @ObservationIgnored private(set) var activeServer: ServerID?

  /// Internal: only `ConnectionStore` creates the log.
  init() {}

  /// Records `entry` as its source's latest failure.
  /// Ignored when `server != activeServer` (a late failure from a previous server) or when `entry.error == .cancelled`
  /// (the app cancelled; nothing failed). When adding a new source would exceed `capacity`, the entry with the oldest
  /// `at` is evicted first.
  public func record(_ entry: Entry, server: ServerID) {
    guard let activeServer, server == activeServer, entry.error != .cancelled else { return }
    if latest[entry.source] == nil, latest.count >= Self.capacity {
      let oldest = latest.values.min { lhs, rhs in
        lhs.at != rhs.at ? lhs.at < rhs.at : lhs.source.key < rhs.source.key
      }
      if let oldest { latest[oldest.source] = nil }
    }
    latest[entry.source] = entry
  }

  /// Entries sorted by `at` descending, then `source.key` ascending (deterministic for equal times).
  public var newestFirst: [Entry] {
    latest.values.sorted { lhs, rhs in
      lhs.at != rhs.at ? lhs.at > rhs.at : lhs.source.key < rhs.source.key
    }
  }

  /// Called by `ConnectionStore` whenever `active` is assigned. With a different id (including to or from `nil`) it
  /// sets `activeServer` and clears `latest`. The same id is a no-op, so a snapshot that keeps the active server keeps
  /// the log.
  func noteActiveServer(_ id: ServerID?) {
    guard id != activeServer else { return }
    activeServer = id
    if !latest.isEmpty { latest = [:] }
  }
}
