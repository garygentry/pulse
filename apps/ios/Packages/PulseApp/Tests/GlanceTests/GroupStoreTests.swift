import Foundation
import GlanceCore
import PulseKit
import PulseTestSupport
import Testing
@testable import Glance

@Suite struct GroupStoreTests {
  static let key = GlanceServerKey(UUID(uuidString: "00000000-0000-4000-8000-000000000001")!)
  static let other = GlanceServerKey(UUID(uuidString: "00000000-0000-4000-8000-000000000002")!)
  static let t0 = Date(timeIntervalSince1970: 1_767_225_600)

  /// A fresh store over a temporary container, plus the container URL for direct file access.
  static func makeStore() -> (GroupStore, URL) {
    let dir = FileManager.default.temporaryDirectory
      .appending(path: "GroupStoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    return (GroupStore(resolution: .entitlement(dir)), dir)
  }

  static func mirror() -> GroupMirror {
    let handshake = MirroredHandshake(outcome: "compatible", contract: ContractVersion(major: 1, minor: 2),
                                      capabilities: ["push", "writes"], at: t0)
    let server = MirroredServer(id: key, nickname: "Example", baseURL: URL(string: "https://pulse.example.com/")!,
                                handshake: handshake)
    return GroupMirror(servers: [server], activeID: key, pushServerID: key, writeHints: [:], publishedAt: t0,
                       debugTransport: nil)
  }

  static func follows() -> FollowsMirror {
    FollowsMirror(follows: [MirroredFollow(server: key, fingerprint: "0000000000000001", activityID: "activity-1",
                                           startedAt: t0, lastUpdateAt: nil)])
  }

  static func snapshot(_ key: GlanceServerKey = key, writer: GlanceSnapshot.Writer = .app) -> GlanceSnapshot {
    GlanceSnapshot(server: key, fetchedAt: t0, lastAttemptAt: t0, overview: nil, lastError: nil, writer: writer)
  }

  /// Writes a widget-owned cache directly (the store offers no such write).
  static func writeWidgetCache(_ key: GlanceServerKey, in dir: URL) throws {
    try GroupFiles.write(GroupFiles.encode(snapshot(key, writer: .widget)),
                         to: dir.appending(path: GroupPaths.cache(.widget, server: key)))
  }

  static func exists(_ relative: String, in dir: URL) -> Bool {
    FileManager.default.fileExists(atPath: dir.appending(path: relative).path(percentEncoded: false))
  }

  // MARK: Round trips

  @Test func rootIsGlanceUnderTheContainer() {
    let (store, dir) = Self.makeStore()
    #expect(store.root.standardizedFileURL.path(percentEncoded: false).hasSuffix("/glance/"))
    let trim = { (u: URL) in u.standardizedFileURL.path(percentEncoded: false).trimmingCharacters(in: ["/"]) }
    #expect(trim(store.root.deletingLastPathComponent()) == trim(dir))
    #expect(store.resolution == .entitlement(dir))
  }

  @Test func mirrorRoundTrip() async throws {
    let (store, dir) = Self.makeStore()
    defer { try? FileManager.default.removeItem(at: dir) }
    try await store.writeMirror(Self.mirror())
    #expect(await store.readMirror() == Self.mirror())
    #expect(Self.exists(GroupPaths.mirror, in: dir))
  }

  @Test func followsRoundTrip() async throws {
    let (store, dir) = Self.makeStore()
    defer { try? FileManager.default.removeItem(at: dir) }
    try await store.writeFollows(Self.follows())
    #expect(await store.readFollows() == Self.follows())
  }

  @Test func appSnapshotRoundTrip() async throws {
    let (store, dir) = Self.makeStore()
    defer { try? FileManager.default.removeItem(at: dir) }
    try await store.writeAppSnapshot(Self.snapshot())
    try Self.writeWidgetCache(Self.key, in: dir)
    let read = await store.readSnapshots(for: Self.key)
    #expect(read.app == Self.snapshot())
    #expect(read.widget == Self.snapshot(writer: .widget))
    #expect(Self.exists(GroupPaths.cache(.app, server: Self.key), in: dir))
  }

  // MARK: Failure reads

  @Test func missingReadsAsNil() async {
    let (store, _) = Self.makeStore()
    #expect(await store.readMirror() == nil)
    #expect(await store.readFollows() == nil)
    let read = await store.readSnapshots(for: Self.key)
    #expect(read.app == nil)
    #expect(read.widget == nil)
  }

  @Test func unknownVersionReadsAsNil() async throws {
    let (store, dir) = Self.makeStore()
    defer { try? FileManager.default.removeItem(at: dir) }
    var mirror = Self.mirror()
    mirror.formatVersion = 2
    try GroupFiles.write(GroupFiles.encode(mirror), to: dir.appending(path: GroupPaths.mirror))
    var snapshot = Self.snapshot()
    snapshot.formatVersion = 9
    try GroupFiles.write(GroupFiles.encode(snapshot), to: dir.appending(path: GroupPaths.cache(.app, server: Self.key)))
    #expect(await store.readMirror() == nil)
    #expect(await store.readSnapshots(for: Self.key).app == nil)
  }

  @Test func undecodableReadsAsNil() async throws {
    let (store, dir) = Self.makeStore()
    defer { try? FileManager.default.removeItem(at: dir) }
    try GroupFiles.write(Data("not json".utf8), to: dir.appending(path: GroupPaths.mirror))
    try GroupFiles.write(Data(#"{"formatVersion":1,"follows":"nope"}"#.utf8),
                         to: dir.appending(path: GroupPaths.follows))
    #expect(await store.readMirror() == nil)
    #expect(await store.readFollows() == nil)
  }

  // MARK: Deletes

  @Test func deleteCachesRemovesBoth() async throws {
    let (store, dir) = Self.makeStore()
    defer { try? FileManager.default.removeItem(at: dir) }
    try await store.writeAppSnapshot(Self.snapshot())
    try Self.writeWidgetCache(Self.key, in: dir)
    try await store.writeAppSnapshot(Self.snapshot(Self.other))
    #expect(await store.deleteCaches(for: Self.key) == 0)
    #expect(!Self.exists(GroupPaths.cache(.app, server: Self.key), in: dir))
    #expect(!Self.exists(GroupPaths.cache(.widget, server: Self.key), in: dir))
    #expect(Self.exists(GroupPaths.cache(.app, server: Self.other), in: dir))
  }

  @Test func deleteCachesOfMissingFilesSucceeds() async {
    let (store, _) = Self.makeStore()
    #expect(await store.deleteCaches(for: Self.key) == 0)
  }

  @Test func sweepKeepsSavedKeysOnly() async throws {
    let (store, dir) = Self.makeStore()
    defer { try? FileManager.default.removeItem(at: dir) }
    try await store.writeAppSnapshot(Self.snapshot())
    try await store.writeAppSnapshot(Self.snapshot(Self.other))
    try Self.writeWidgetCache(Self.key, in: dir)
    try Self.writeWidgetCache(Self.other, in: dir)
    let junk = "\(GroupPaths.cacheDirectory(.app))/junk.json"
    try GroupFiles.write(Data("{}".utf8), to: dir.appending(path: junk))
    let stray = "\(GroupPaths.cacheDirectory(.widget))/notes.txt"
    try GroupFiles.write(Data("x".utf8), to: dir.appending(path: stray))

    #expect(await store.sweepOrphanCaches(keeping: [Self.key]) == 0)

    #expect(Self.exists(GroupPaths.cache(.app, server: Self.key), in: dir))
    #expect(Self.exists(GroupPaths.cache(.widget, server: Self.key), in: dir))
    #expect(!Self.exists(GroupPaths.cache(.app, server: Self.other), in: dir))
    #expect(!Self.exists(GroupPaths.cache(.widget, server: Self.other), in: dir))
    #expect(!Self.exists(junk, in: dir))
    #expect(!Self.exists(stray, in: dir))
  }

  @Test("sweep leaves widget-refresh untouched")
  func sweepLeavesWidgetRefreshUntouched() async throws {
    let (store, dir) = Self.makeStore()
    defer { try? FileManager.default.removeItem(at: dir) }
    let record = "glance/widget-refresh/PulseHomeWidget.json"
    try GroupFiles.write(Data(#"{"formatVersion":1}"#.utf8), to: dir.appending(path: record))
    try await store.writeMirror(Self.mirror())
    try await store.writeAppSnapshot(Self.snapshot(Self.other))
    #expect(await store.sweepOrphanCaches(keeping: []) == 0)
    #expect(await store.deleteCaches(for: Self.other) == 0)
    #expect(Self.exists(record, in: dir))
    #expect(Self.exists(GroupPaths.mirror, in: dir))
  }

  @Test func sweepOfMissingDirectoriesIsANoOp() async {
    let (store, _) = Self.makeStore()
    #expect(await store.sweepOrphanCaches(keeping: [Self.key]) == 0)
  }

  @Test func keptNameRules() {
    #expect(GroupStore.isKept("\(Self.key.description).json", keeping: [Self.key]))
    #expect(GroupStore.isKept("\(Self.key.description.lowercased()).json", keeping: [Self.key]))
    #expect(!GroupStore.isKept("\(Self.other.description).json", keeping: [Self.key]))
    #expect(!GroupStore.isKept(Self.key.description, keeping: [Self.key]))
    #expect(!GroupStore.isKept("junk.json", keeping: [Self.key]))
  }

  // MARK: Protection

  @Test func filesCarryProtectionWhenReported() async throws {
    let (store, dir) = Self.makeStore()
    defer { try? FileManager.default.removeItem(at: dir) }
    try await store.writeMirror(Self.mirror())
    let attributes = try FileManager.default.attributesOfItem(
      atPath: dir.appending(path: GroupPaths.mirror).path(percentEncoded: false))
    guard let protection = attributes[.protectionKey] as? FileProtectionType else { return }  // simulator: none
    #expect(protection == .completeUntilFirstUserAuthentication)
  }

  // MARK: No paths

  @Test func errorsCarryNoPath() {
    let errors: [GroupFileError] = [.containerUnavailable, .encodeFailed, .writeFailed(code: 4),
                                    .deleteFailed(code: 513)]
    for error in errors {
      let text = String(describing: error) + String(reflecting: error)
      #expect(!text.contains("/"), "\(text)")
    }
  }

  @Test func storageStatusCarriesNoPath() {
    let status = GlanceStorageStatus.ok(resolution: "entitlement", lastMirrorError: .writeFailed(code: 13),
                                        lastSnapshotError: nil)
    #expect(!String(describing: status).contains("/"))
    #expect(GlanceStorageStatus.unavailable != status)
  }

  @Test func logCallsInterpolateNoPath() throws {
    let text = try SourceTree.read("Packages/PulseApp/Sources/Glance/GroupStore.swift")
    let lines = text.split(separator: "\n").filter { $0.contains("glance.group.") }
    #expect(lines.count >= 4)
    for line in lines {
      for forbidden in ["url", "URL", "path", "root", "container", "target", "directory"] {
        #expect(!line.contains("\\(\(forbidden)"), "\(line)")
      }
    }
  }
}
