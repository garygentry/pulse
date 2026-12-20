import Foundation
import PulseKit

/// Why a widget fetch failed. Persisted.
public enum GlanceFetchError: String, Codable, Sendable, Equatable, Error {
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

extension GlanceFetchError {
  /// Classify a `PulseError`. The switch is exhaustive with no `default`, so a new `PulseError` case fails to
  /// compile here until it is classified.
  public init(_ error: PulseError) {
    switch error {
    case .unreachable: self = .unreachable
    case .timeout: self = .timeout
    // The system cut the fetch short; it counts toward the fetch throttle like a timeout.
    case .cancelled: self = .timeout
    case .certificateUntrusted: self = .certificate
    case .nonPulse(.redirect), .nonPulse(.unauthorized), .nonPulse(.notJSON): self = .nonPulse
    case .incompatible: self = .incompatible
    case .notReady, .server, .bundle, .decoding: self = .server
    }
  }
}

extension GlanceSnapshot {
  /// Merge the app and widget caches for one server: values (`overview`, `fetchedAt`) come from the later
  /// `fetchedAt` (nil is earliest; a tie goes to the `.app` writer), and the error (`lastError`, `lastAttemptAt`,
  /// `writer`) from the later `lastAttemptAt` (a tie goes to the one without an error, then to `.app`).
  /// A newer failure therefore never hides older good values. Snapshots for different servers are not merged:
  /// the one with the later `lastAttemptAt` is returned.
  public static func merged(_ a: GlanceSnapshot?, _ b: GlanceSnapshot?) -> GlanceSnapshot? {
    guard let a else { return b }
    guard let b else { return a }
    if a.server != b.server { return b.lastAttemptAt > a.lastAttemptAt ? b : a }

    let values: GlanceSnapshot
    let aFetched = a.fetchedAt ?? .distantPast
    let bFetched = b.fetchedAt ?? .distantPast
    if aFetched == bFetched {
      values = b.writer == .app && a.writer != .app ? b : a
    } else {
      values = bFetched > aFetched ? b : a
    }

    let errorSource: GlanceSnapshot
    if a.lastAttemptAt != b.lastAttemptAt {
      errorSource = b.lastAttemptAt > a.lastAttemptAt ? b : a
    } else if (a.lastError == nil) != (b.lastError == nil) {
      errorSource = a.lastError == nil ? a : b
    } else {
      errorSource = b.writer == .app && a.writer != .app ? b : a
    }

    return GlanceSnapshot(server: a.server, fetchedAt: values.fetchedAt, lastAttemptAt: errorSource.lastAttemptAt,
                          overview: values.overview, lastError: errorSource.lastError, writer: errorSource.writer)
  }

  /// A successful fetch: the new `overview`, `fetchedAt = lastAttemptAt = at`, no error.
  public static func afterSuccess(server: GlanceServerKey, overview: OverviewSnapshotV2, at: Date,
                                  writer: Writer) -> GlanceSnapshot {
    GlanceSnapshot(server: server, fetchedAt: at, lastAttemptAt: at, overview: overview, lastError: nil, writer: writer)
  }

  /// A failed fetch: carries `previous`'s `overview` and `fetchedAt` unchanged and records the attempt and error.
  /// Pass the *merged* snapshot as `previous` so the newer values survive.
  public static func afterFailure(server: GlanceServerKey, previous: GlanceSnapshot?, error: GlanceFetchError,
                                  at: Date, writer: Writer) -> GlanceSnapshot {
    GlanceSnapshot(server: server, fetchedAt: previous?.fetchedAt, lastAttemptAt: at, overview: previous?.overview,
                   lastError: error, writer: writer)
  }

  /// True when `merged` is nil, or at least `GlanceTiming.widgetFetchThrottle` has passed since its last attempt
  /// (failures count). A `lastAttemptAt` in the future (the clock moved back) is due.
  public static func isFetchDue(_ merged: GlanceSnapshot?, now: Date) -> Bool {
    guard let merged else { return true }
    let elapsed = now.timeIntervalSince(merged.lastAttemptAt)
    if elapsed < 0 { return true }
    let throttle = GlanceTiming.widgetFetchThrottle.components
    let throttleSeconds = Double(throttle.seconds) + Double(throttle.attoseconds) / 1e18
    return elapsed >= throttleSeconds
  }
}
