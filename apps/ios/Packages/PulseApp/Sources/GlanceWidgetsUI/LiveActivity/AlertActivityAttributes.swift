import ActivityKit
import Foundation
import GlanceCore
import PulseKit

/// The followed alert. Static for the activity's lifetime; the changing part is `AlertActivityState`.
public struct AlertActivityAttributes: ActivityAttributes, Sendable, Hashable {
  /// The content the server pushes (and the app sets locally before the first push).
  public typealias ContentState = AlertActivityState
  /// `GlanceServerKey.description` of the push server.
  public var server: String
  /// The followed alert's fingerprint.
  public var fingerprint: String

  /// Attributes for `fingerprint` on `server`.
  public init(server: GlanceServerKey, fingerprint: String) {
    self.server = server.description
    self.fingerprint = fingerprint
  }
}

extension AlertActivityAttributes {
  /// `GlanceServerKey(validating: server)`; nil for a malformed value.
  public var serverKey: GlanceServerKey? { GlanceServerKey(validating: server) }

  /// The alert's detail deep link (`via=glance`), or nil when `serverKey` is nil or the fingerprint is malformed.
  public var detailURL: URL? {
    guard let serverKey else { return nil }
    return GlanceRoute.alert(fingerprint: fingerprint, server: serverKey).url
  }
}
