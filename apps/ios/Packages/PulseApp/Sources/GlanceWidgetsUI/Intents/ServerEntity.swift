import AppIntents
import GlanceCore

/// A saved server as the widget editor shows it: id and nickname only, never its address.
public struct ServerEntity: AppEntity, Sendable, Hashable {
  /// The id of the synthetic "Active server" entity.
  public static let activeID = "active"
  /// The synthetic entity that follows the app's active server.
  public static let activeServer = ServerEntity(id: activeID, nickname: nil)
  // Literal: AppIntents metadata must resolve in the main (extension) bundle (`GlanceWidgetsStrings.serverEntityType`).
  public static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Server")
  public static let defaultQuery = ServerEntityQuery()

  /// `GlanceServerKey.description`, or `activeID`.
  public let id: String
  /// The saved nickname; nil for the synthetic entity. Display text only.
  public let nickname: String?

  /// An entity for `id` with `nickname`.
  public init(id: String, nickname: String?) {
    self.id = id
    self.nickname = nickname
  }

  public var displayRepresentation: DisplayRepresentation {
    nickname.map { DisplayRepresentation(title: "\($0)") }
      ?? DisplayRepresentation(title: GlanceWidgetsStrings.activeServerOption)
  }
}

/// Reads the shared mirror only. Never contacts a server.
public struct ServerEntityQuery: EntityQuery {
  /// Injected for tests; defaults to the live container.
  let files: @Sendable () -> GlanceGroupFiles?

  public init() {
    self.files = { GlanceGroupFiles.live() }
  }

  init(files: @escaping @Sendable () -> GlanceGroupFiles?) {
    self.files = files
  }

  /// Entities for saved ids, in the order asked. Unknown or invalid ids are omitted, so WidgetKit keeps the stored
  /// value and the widget shows "server removed". `activeID` always resolves. Never throws.
  public func entities(for identifiers: [String]) async throws -> [ServerEntity] {
    let saved = mirroredEntities()
    return identifiers.compactMap { id in
      if id == ServerEntity.activeID { return .activeServer }
      guard let key = GlanceServerKey(validating: id) else { return nil }
      return saved.first { $0.id == key.description }
    }
  }

  /// `activeServer` first, then every mirrored server in mirror order. Never throws.
  public func suggestedEntities() async throws -> [ServerEntity] {
    [.activeServer] + mirroredEntities()
  }

  /// `activeServer`.
  public func defaultResult() async -> ServerEntity? {
    .activeServer
  }

  /// The mirror's servers as entities; empty when the container or the mirror is unavailable.
  private func mirroredEntities() -> [ServerEntity] {
    guard let mirror = files()?.readMirror() else { return [] }
    return mirror.servers.map { ServerEntity(id: $0.id.description, nickname: $0.nickname) }
  }
}
