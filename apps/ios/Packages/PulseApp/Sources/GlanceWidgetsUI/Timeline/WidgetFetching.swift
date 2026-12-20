import Foundation
import GlanceCore
import PulseKit

/// One overview fetch. Never throws; failures are typed.
public protocol WidgetFetching: Sendable {
  /// Fetch `server`'s overview, using `mirror` for the transport policy. No credential is sent.
  func overview(for server: MirroredServer, mirror: GroupMirror) async -> Result<OverviewSnapshotV2, GlanceFetchError>
}

/// Records one configuration's refresh in its kind's refresh record. Never throws; a failure is logged only.
/// The live implementation is the extension's single writer of the refresh records.
public protocol WidgetRefreshRecording: Sendable {
  /// Insert or replace `entry` (by selection) in `kind`'s record.
  func record(kind: GlanceWidgetKind, entry: WidgetRefreshRecord.Entry) async
}
