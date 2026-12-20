import AppIntents
import GlanceWidgetsUI

/// Pulls the shared package's App Intents metadata (the server configuration intent and entity) into the
/// extension's metadata, so the widget editor can offer the server parameter.
struct PulseWidgetsIntentsPackage: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] {
        [GlanceWidgetsIntentsPackage.self]
    }
}
