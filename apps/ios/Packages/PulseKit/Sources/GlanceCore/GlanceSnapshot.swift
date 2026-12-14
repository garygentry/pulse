import Foundation
import PulseKit

/// Why a widget fetch failed. Persisted.
public enum GlanceFetchError: String, Codable, Sendable, Equatable {
  case unreachable, timeout, certificate, nonPulse, incompatible, server
}

/// One cached overview fetch for one server (`glance/cache/{app|widget}/<key>.json`).
public struct GlanceSnapshot: Codable, Sendable, Equatable {
  /// The file format this build writes; an unknown value reads as no data.
  public static let formatVersion = 1

  /// Which process wrote the file. Each cache directory has a single writer.
  public enum Writer: String, Codable, Sendable {
    case app, widget
  }

  public var formatVersion: Int
  public var server: GlanceServerKey
  /// Time of the last *successful* fetch; nil if never.
  public var fetchedAt: Date?
  /// Time of the last attempt, success or not.
  public var lastAttemptAt: Date
  /// The last good overview; carried forward unchanged on failure.
  public var overview: OverviewSnapshotV2?
  /// Nil after a success.
  public var lastError: GlanceFetchError?
  public var writer: Writer

  public init(formatVersion: Int = GlanceSnapshot.formatVersion, server: GlanceServerKey, fetchedAt: Date?,
              lastAttemptAt: Date, overview: OverviewSnapshotV2?, lastError: GlanceFetchError?, writer: Writer) {
    self.formatVersion = formatVersion
    self.server = server
    self.fetchedAt = fetchedAt
    self.lastAttemptAt = lastAttemptAt
    self.overview = overview
    self.lastError = lastError
    self.writer = writer
  }
}
