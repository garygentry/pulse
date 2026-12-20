import AppIntents
import GlanceCore

/// Per-instance server choice. Nil, or the synthetic "Active server" entity, follows the app's active server.
public struct SelectServerIntent: WidgetConfigurationIntent {
  // AppIntents metadata must be literal and resolve in the main (extension) bundle, so these mirror the
  // `GlanceWidgetsStrings` defaults instead of naming them.
  public static let title: LocalizedStringResource = "Select Server"
  public static let description = IntentDescription("Choose which server this widget shows.")

  /// The chosen server. Untrusted: validated on every read.
  @Parameter(title: "Server")
  public var server: ServerEntity?

  public init() {}

  /// A configuration that already names `server` (tests and previews).
  public init(server: ServerEntity?) {
    self.server = server
  }

  /// The selection this configuration means. Never throws, never does I/O.
  /// - nil or `ServerEntity.activeID` → `.active`;
  /// - a valid UUID string → `.pinned(key)`;
  /// - anything else → nil (treated as a removed pin).
  public var selection: WidgetServerSelection? {
    guard let server, server.id != ServerEntity.activeID else { return .active }
    return GlanceServerKey(validating: server.id).map(WidgetServerSelection.pinned)
  }
}
