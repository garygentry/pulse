import Foundation
import PulseKit

/// The reads `ViewStore` and `HistoryLoader` make. `PulseClient` conforms; tests use a stub actor.
/// `AnyObject` so the session can compare client identity with `ObjectIdentifier`.
public protocol MonitoringReader: AnyObject, Sendable {
  /// The base URL the reader talks to; `nonisolated` on `PulseClient`.
  nonisolated var baseURL: URL { get }
  func overview() async throws(PulseError) -> OverviewSnapshotV2
  func alerts() async throws(PulseError) -> AlertsPayload
  func estate() async throws(PulseError) -> EstatePayload
  func timeline() async throws(PulseError) -> TimelinePayload
  func targetHistory(drilldownID: String, query: OpenEnum<TargetQueryID>, range: RangeID?)
    async throws(PulseError) -> HistoryPayload
  func alertHistory(range: RangeID?) async throws(PulseError) -> IntervalHistoryPayload
  func checkHistory(endpoint: String, range: RangeID?) async throws(PulseError) -> EndpointHistoryPayload
  /// The Timeline no-data probe only.
  func estateHistory(_ query: OpenEnum<EstateQueryID>, range: RangeID?) async throws(PulseError) -> HistoryPayload
}

extension PulseClient: MonitoringReader {}

/// Returns the reader for the active connection right now, or `nil` with no connection.
/// Called on every fetch and never cached, because `ConnectionStore.client` is not observable. The result is an
/// `AnyObject`, so identity compares.
typealias ReaderResolver = @MainActor () -> (any MonitoringReader)?
