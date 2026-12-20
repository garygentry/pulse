import ConnectionStore
import Foundation
import GlanceCore

/// Deletes everything Glance holds for a removed server. Registered once at install.
///
/// Runs inside the store's bounded removal cleanup, after the store has put the server in `pendingRemovals`, so the
/// mirror published here already leaves it out. Never calls a `ConnectionStore` mutation (the participant contract).
/// If it is cancelled at the deadline, the next observation-driven mirror publish excludes the server and its orphan
/// sweep deletes any cache left behind.
struct GlanceRemovalParticipant: ServerRemovalParticipant {
  /// Main-actor classes and an actor, so `Sendable`.
  let mirror: MirrorPublisher
  let groupStore: GroupStore?
  let reloader: WidgetReloadCoalescer

  func prepareForRemoval(of server: ServerID) async {
    // Ending the server's Live Activities (and dropping its follows) runs first here once Live Activities exist.
    _ = await groupStore?.deleteCaches(for: GlanceServerKey(server))
    await mirror.publishNow()
    await MainActor.run { reloader.reloadAll() }
  }
}
