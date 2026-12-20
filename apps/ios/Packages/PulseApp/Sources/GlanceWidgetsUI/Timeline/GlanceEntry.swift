import Foundation
import GlanceCore
import WidgetKit

/// One rendered moment of a widget.
public struct GlanceEntry: TimelineEntry, Sendable {
  /// When WidgetKit shows this entry; also the "now" every relative label uses.
  public let date: Date
  /// What to show.
  public let state: WidgetState
  /// The resolved server, or nil for `.notSetUp`/`.serverRemoved`.
  public let server: GlanceServerKey?
  /// The server's nickname, or nil.
  public let nickname: String?
  /// True when the instance is pinned to a server that is not the active one.
  public let isPinnedElsewhere: Bool

  /// Memberwise.
  public init(date: Date, state: WidgetState, server: GlanceServerKey?, nickname: String?, isPinnedElsewhere: Bool) {
    self.date = date
    self.state = state
    self.server = server
    self.nickname = nickname
    self.isPinnedElsewhere = isPinnedElsewhere
  }

  /// A fixed placeholder for the widget gallery (redacted): loading, no server, no nickname. Performs no I/O.
  public static func placeholder(at date: Date) -> GlanceEntry {
    GlanceEntry(date: date, state: .loading, server: nil, nickname: nil, isPinnedElsewhere: false)
  }
}
