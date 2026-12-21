import AppIntents
import GlanceWidgetsUI

/// Pulls the shared package's App Intents metadata into the app's, so the Live Activity's Acknowledge and Unfollow
/// intents run in the app process, where Glance fills their handler slots.
struct PulseAppIntentsPackage: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] {
        [GlanceWidgetsIntentsPackage.self]
    }
}
