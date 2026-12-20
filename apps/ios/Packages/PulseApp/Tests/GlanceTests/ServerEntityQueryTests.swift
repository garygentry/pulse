import Foundation
import GlanceCore
@testable import GlanceWidgetsUI
import PulseKit
import Testing

@Suite struct ServerEntityQueryTests {
  typealias S = GroupStoreTests

  static func make() -> (GlanceGroupFiles, URL) {
    let dir = FileManager.default.temporaryDirectory
      .appending(path: "ServerEntityQueryTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    return (GlanceGroupFiles(root: dir), dir)
  }

  static func twoServerMirror() -> GroupMirror {
    var mirror = S.mirror()
    let second = MirroredServer(id: S.other, nickname: "Lab", baseURL: URL(string: "https://lab.example.com/")!,
                                handshake: nil)
    mirror.servers = [second] + mirror.servers
    return mirror
  }

  static func query(_ files: GlanceGroupFiles?) -> ServerEntityQuery {
    ServerEntityQuery(files: { files })
  }

  @Test func suggestionsAreActiveThenMirrorOrder() async throws {
    let (files, dir) = Self.make()
    defer { try? FileManager.default.removeItem(at: dir) }
    try GroupFiles.write(GroupFiles.encode(Self.twoServerMirror()), to: dir.appending(path: GroupPaths.mirror))
    let suggested = try await Self.query(files).suggestedEntities()
    #expect(suggested == [
      .activeServer,
      ServerEntity(id: S.other.description, nickname: "Lab"),
      ServerEntity(id: S.key.description, nickname: "Example"),
    ])
  }

  @Test func missingMirrorSuggestsOnlyActive() async throws {
    let (files, dir) = Self.make()
    defer { try? FileManager.default.removeItem(at: dir) }
    #expect(try await Self.query(files).suggestedEntities() == [.activeServer])
    #expect(try await Self.query(nil).suggestedEntities() == [.activeServer])
  }

  @Test func unknownVersionMirrorSuggestsOnlyActive() async throws {
    let (files, dir) = Self.make()
    defer { try? FileManager.default.removeItem(at: dir) }
    try GroupFiles.write(Data(#"{"formatVersion":2}"#.utf8), to: dir.appending(path: GroupPaths.mirror))
    #expect(try await Self.query(files).suggestedEntities() == [.activeServer])
    #expect(try await Self.query(files).entities(for: [S.key.description]).isEmpty)
  }

  @Test func unknownAndInvalidIdsAreOmitted() async throws {
    let (files, dir) = Self.make()
    defer { try? FileManager.default.removeItem(at: dir) }
    try GroupFiles.write(GroupFiles.encode(S.mirror()), to: dir.appending(path: GroupPaths.mirror))
    let ids = [S.other.description, "garbage", S.key.description.lowercased()]
    #expect(try await Self.query(files).entities(for: ids) == [
      ServerEntity(id: S.key.description, nickname: "Example"),
    ])
  }

  @Test func activeAlwaysResolves() async throws {
    #expect(try await Self.query(nil).entities(for: ["active"]) == [.activeServer])
    #expect(await Self.query(nil).defaultResult() == .activeServer)
  }

  @Test func selectionMapsNil() {
    #expect(SelectServerIntent(server: nil).selection == .active)
  }

  @Test func selectionMapsActive() {
    #expect(SelectServerIntent(server: .activeServer).selection == .active)
  }

  @Test func selectionMapsUUID() {
    let intent = SelectServerIntent(server: ServerEntity(id: S.key.description, nickname: "Example"))
    #expect(intent.selection == .pinned(S.key))
  }

  @Test func selectionMapsGarbageToNil() {
    #expect(SelectServerIntent(server: ServerEntity(id: "not-a-uuid", nickname: "x")).selection == nil)
    #expect(SelectServerIntent(server: ServerEntity(id: "", nickname: nil)).selection == nil)
  }

  @Test func displayShowsNicknameOrActiveServer() {
    #expect(ServerEntity.activeServer.nickname == nil)
    #expect(ServerEntity(id: S.key.description, nickname: "Example").nickname == "Example")
  }
}
