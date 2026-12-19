import ConnectionStore
import GlanceCore

extension GlanceServerKey {
  /// The key for a saved server. Total: the same UUID.
  public init(_ id: ServerID) { self.init(id.raw) }
}

extension ServerID {
  /// The saved-server id for a key. Total; callers still check the id is saved.
  public init(_ key: GlanceServerKey) { self.init(raw: key.raw) }
}
