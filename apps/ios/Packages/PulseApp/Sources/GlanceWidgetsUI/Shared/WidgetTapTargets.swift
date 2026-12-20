import Foundation
import GlanceCore
import PulseKit
import WidgetKit

/// The URL each tappable element of a widget opens. Every URL comes from GlanceCore's `GlanceRoute`, so Monitoring
/// routes carry `server=<key>` and `via=glance`. A widget with no saved server opens onboarding and a widget whose
/// pinned server was removed opens Settings, whatever element is tapped.
public enum WidgetTapTargets {
  /// The whole-widget URL (`widgetURL`): Home on medium and large, Firing on small and the accessory families.
  public static func background(for entry: GlanceEntry, family: WidgetFamily) -> URL? {
    if let fixed = fixedRoute(for: entry.state) { return fixed.url }
    guard let key = entry.server else { return nil }
    if WidgetListLimits.listFamily(family) != nil { return GlanceRoute.home(server: key).url }
    return GlanceRoute.firing(server: key).url
  }

  /// The count's `Link` on medium and large: Firing.
  public static func count(for entry: GlanceEntry) -> URL? {
    if let fixed = fixedRoute(for: entry.state) { return fixed.url }
    return entry.server.flatMap { GlanceRoute.firing(server: $0).url }
  }

  /// One alert row's `Link`: that alert's detail, falling back to Firing when the alert URL cannot be built.
  public static func row(_ row: OverviewAlertSummary, for entry: GlanceEntry) -> URL? {
    if let fixed = fixedRoute(for: entry.state) { return fixed.url }
    guard let key = entry.server else { return nil }
    return GlanceRoute.alert(fingerprint: row.fingerprint, server: key).url ?? GlanceRoute.firing(server: key).url
  }

  /// The "+N more" `Link`: Firing.
  public static func more(for entry: GlanceEntry) -> URL? {
    count(for: entry)
  }

  /// The route that replaces every element's URL in a state with no usable server, or nil.
  static func fixedRoute(for state: WidgetState) -> GlanceRoute? {
    switch state {
    case .serverRemoved: .settings
    case .notSetUp: .onboarding
    case .loading, .incompatible, .unreachable, .alertDataNotCurrent, .stale, .current: nil
    }
  }
}
