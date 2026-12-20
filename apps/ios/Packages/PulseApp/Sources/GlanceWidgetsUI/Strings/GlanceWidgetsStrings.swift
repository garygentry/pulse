import Foundation

/// GlanceWidgetsUI display strings. Each member is a direct `LocalizedStringResource` initialiser with literal key,
/// default value and comment, so string extraction fills this module's `Localizable.xcstrings`. The bundle is given
/// by URL because the strings are resolved in the widget extension and in the widget editor, outside this module.
public enum GlanceWidgetsStrings {
  /// Title of the widget configuration intent.
  public static var selectServerTitle: LocalizedStringResource {
    LocalizedStringResource("widget.config.selectServer.title", defaultValue: "Select Server",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Title of the widget configuration that chooses which server the widget shows.")
  }

  /// Description of the widget configuration intent.
  public static var selectServerDescription: LocalizedStringResource {
    LocalizedStringResource("widget.config.selectServer.description",
                            defaultValue: "Choose which server this widget shows.",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Description of the widget configuration that chooses the widget's server.")
  }

  /// Title of the server parameter in the widget editor.
  public static var selectServerParameter: LocalizedStringResource {
    LocalizedStringResource("widget.config.selectServer.parameter", defaultValue: "Server",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Widget editor parameter title for the server the widget shows.")
  }

  /// Display name of the server entity type.
  public static var serverEntityType: LocalizedStringResource {
    LocalizedStringResource("widget.config.serverEntity.type", defaultValue: "Server",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Type name of a saved Pulse server in the widget editor.")
  }

  /// The synthetic option that follows the app's active server.
  public static var activeServerOption: LocalizedStringResource {
    LocalizedStringResource("widget.config.activeServer", defaultValue: "Active server",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Widget editor option: the widget follows whichever server is active in the app.")
  }
}
