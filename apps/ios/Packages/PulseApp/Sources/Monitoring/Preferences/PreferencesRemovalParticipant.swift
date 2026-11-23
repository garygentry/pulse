import ConnectionStore
import Foundation

/// Deletes a removed server's collapsed overview groups. Touches only `UserDefaults` and never calls back into the
/// store; the global overview choice is kept. Concurrency: a `Sendable` struct that runs on whatever executor the
/// registry calls it from.
struct PreferencesRemovalParticipant: ServerRemovalParticipant {
  /// The defaults to clean; production passes `{ .standard }`. A closure because `UserDefaults` is used, not
  /// stored, off the main actor.
  let defaults: @Sendable () -> UserDefaults

  func prepareForRemoval(of server: ServerID) async {
    defaults().removeObject(forKey: ViewPreferences.collapsedKey(server))
  }
}
