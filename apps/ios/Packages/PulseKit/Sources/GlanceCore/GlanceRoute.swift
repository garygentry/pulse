import Foundation
import MonitoringCore

/// Where a widget, Live Activity or Control tap opens the app. Every URL is a `pulse://open/…` link the app's
/// router accepts; Monitoring routes carry `server=<key>` and then `via=glance`.
public enum GlanceRoute: Sendable, Equatable {
  case alert(fingerprint: String, server: GlanceServerKey)
  case firing(server: GlanceServerKey)
  case home(server: GlanceServerKey)
  case settings
  case onboarding

  /// The query parameter marking a link that came from a glance surface.
  public static let viaParameter = "via"
  /// The value of `viaParameter`.
  public static let viaValue = "glance"

  /// The deep link, or nil when the fingerprint is not 16 lowercase hex digits or the URL would exceed
  /// `MonitoringRouteGrammar.Limits.maxURLBytes`.
  public var url: URL? {
    switch self {
    case .alert(let fingerprint, let server):
      guard Self.isFingerprint(fingerprint) else { return nil }
      return Self.monitoring(.alert(fingerprint: fingerprint), server: server)
    case .firing(let server):
      return Self.monitoring(.alerts(tab: .firing, filters: .none), server: server)
    case .home(let server):
      return Self.bounded("pulse://open/home?server=\(server.description)&\(Self.viaSuffix)")
    case .settings:
      return URL(string: "pulse://open/settings")
    case .onboarding:
      return URL(string: "pulse://open/onboarding")
    }
  }

  private static var viaSuffix: String { "\(viaParameter)=\(viaValue)" }

  private static func monitoring(_ route: MonitoringRoute, server: GlanceServerKey) -> URL? {
    guard let base = MonitoringRouteGrammar.url(for: route, server: server.description) else { return nil }
    return bounded(base.absoluteString + "&" + viaSuffix)
  }

  static func bounded(_ text: String) -> URL? {
    guard text.utf8.count <= MonitoringRouteGrammar.Limits.maxURLBytes else { return nil }
    return URL(string: text)
  }

  private static func isFingerprint(_ value: String) -> Bool {
    value.utf8.count == MonitoringRouteGrammar.Limits.fingerprintLength && value.utf8.allSatisfy(isLowerHex)
  }

  private static func isLowerHex(_ byte: UInt8) -> Bool {
    switch byte {
    case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "a")...UInt8(ascii: "f"): true
    default: false
    }
  }
}
