import ConnectionStore
import Foundation

/// Unregisters the push device when its server is removed. Runs outside the push lane and touches only attachments,
/// UserDefaults, the notification center and the notice center, never a store or registry mutation.
struct PushRemovalParticipant: ServerRemovalParticipant {
  /// A main-actor class, so `Sendable`.
  let controller: PushController

  func prepareForRemoval(of server: ServerID) async { await controller.prepareRemoval(of: server) }
}
