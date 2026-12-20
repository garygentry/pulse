import Foundation
import PulseKit
import Testing
@testable import GlanceCore

@Suite struct GroupFilesTests {
  typealias B = SnapshotBuilders

  static func tempDirectory() -> URL {
    FileManager.default.temporaryDirectory
      .appending(path: "GroupFilesTests-\(UUID().uuidString)", directoryHint: .isDirectory)
  }

  static func mirror(nickname: String = "Example") -> GroupMirror {
    let handshake = MirroredHandshake(outcome: "compatible", contract: ContractVersion(major: 1, minor: 2),
                                      capabilities: ["push", "writes"], at: B.at(5))
    let server = MirroredServer(id: B.key, nickname: nickname, baseURL: URL(string: "https://pulse.example.com/")!,
                                handshake: handshake)
    let hint = DeviceWriteHint(ack: true, silence: false, denial: .server(.known(.capabilityFalse)), at: B.at(7))
    return GroupMirror(servers: [server], activeID: B.key, pushServerID: B.key,
                       writeHints: [B.key.description: hint], publishedAt: B.at(9),
                       debugTransport: .init(mockBaseURLs: [URL(string: "http://127.0.0.1:8080/")!]))
  }

  static func follows() -> FollowsMirror {
    FollowsMirror(follows: [MirroredFollow(server: B.key, fingerprint: "0000000000000001", activityID: "activity-1",
                                           startedAt: B.t0, lastUpdateAt: nil)])
  }

  static func snapshot() -> GlanceSnapshot {
    B.snap(fetched: 10, attempt: 12, overview: "1.0.0", error: nil, writer: .app)
  }

  // MARK: Round trips

  @Test func mirrorRoundTrip() throws {
    let data = try GroupFiles.encode(Self.mirror())
    #expect(GroupFiles.decode(GroupMirror.self, from: data) == .value(Self.mirror()))
  }

  @Test func followsRoundTrip() throws {
    let data = try GroupFiles.encode(Self.follows())
    #expect(GroupFiles.decode(FollowsMirror.self, from: data) == .value(Self.follows()))
  }

  @Test func snapshotRoundTrip() throws {
    let data = try GroupFiles.encode(Self.snapshot())
    #expect(GroupFiles.decode(GlanceSnapshot.self, from: data) == .value(Self.snapshot()))
  }

  @Test func writeThenReadRoundTrip() throws {
    let dir = Self.tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appending(path: GroupPaths.cache(.app, server: B.key))
    try GroupFiles.write(GroupFiles.encode(Self.snapshot()), to: url)
    #expect(GroupFiles.read(GlanceSnapshot.self, at: url) == .value(Self.snapshot()))
    #expect(GroupFiles.read(GlanceSnapshot.self, at: url).value == Self.snapshot())
  }

  // MARK: Failure reads

  @Test func unknownVersion() throws {
    var mirror = Self.mirror()
    mirror.formatVersion = 2
    let data = try GroupFiles.encode(mirror)
    let read = GroupFiles.decode(GroupMirror.self, from: data)
    #expect(read == .unknownVersion(2))
    #expect(read.value == nil)
  }

  @Test func nonIntegerVersion() {
    let data = Data(#"{"formatVersion":"one","follows":[]}"#.utf8)
    #expect(GroupFiles.decode(FollowsMirror.self, from: data) == .unknownVersion(nil))
  }

  @Test(arguments: [#"not json"#, #"{"follows":[]}"#, #"{"formatVersion":1,"follows":"nope"}"#, ""])
  func undecodable(_ text: String) {
    #expect(GroupFiles.decode(FollowsMirror.self, from: Data(text.utf8)) == .undecodable)
  }

  @Test func missingFile() {
    let url = Self.tempDirectory().appending(path: "glance/mirror.json")
    #expect(GroupFiles.read(GroupMirror.self, at: url) == .missing)
  }

  @Test func unreadableFileIsUndecodable() throws {
    // A directory at the file's path cannot be read as data.
    let dir = Self.tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    #expect(GroupFiles.read(GroupMirror.self, at: dir) == .undecodable)
  }

  // MARK: Encoding pin

  @Test func encodedBytesUseSortedKeysAndIntegerSeconds() throws {
    let data = try GroupFiles.encode(Self.follows())
    let text = String(decoding: data, as: UTF8.self)
    #expect(text == #"{"follows":[{"activityID":"activity-1","fingerprint":"0000000000000001","#
      + #""server":"00000000-0000-0000-0000-000000000001","startedAt":1800000000}],"formatVersion":1}"#)
  }

  @Test func encodedBytesDoNotEscapeSlashes() throws {
    let text = String(decoding: try GroupFiles.encode(Self.mirror()), as: UTF8.self)
    #expect(text.contains("https://pulse.example.com/"))
    #expect(!text.contains(#"\/"#))
    #expect(text.contains(#""publishedAt":1800000009"#))
  }

  // MARK: Writes and deletes

  @Test func writeCreatesParentDirectoriesAndReplaces() throws {
    let dir = Self.tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appending(path: "glance/cache/widget/x.json")
    try GroupFiles.write(Data("a".utf8), to: url)
    try GroupFiles.write(Data("b".utf8), to: url)
    #expect(try Data(contentsOf: url) == Data("b".utf8))
  }

  @Test func writeFailureCarriesCodeOnly() throws {
    let dir = Self.tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    // A regular file where the parent directory must go.
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let blocker = dir.appending(path: "glance")
    try Data("x".utf8).write(to: blocker)
    let error = #expect(throws: GroupFileError.self) {
      try GroupFiles.write(Data("a".utf8), to: blocker.appending(path: "mirror.json"))
    }
    guard case .writeFailed = error else {
      Issue.record("expected writeFailed, got \(String(describing: error))")
      return
    }
  }

  @Test func deleteRemovesTheFile() throws {
    let dir = Self.tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appending(path: "glance/follows.json")
    try GroupFiles.write(Data("a".utf8), to: url)
    try GroupFiles.delete(at: url)
    #expect(!FileManager.default.fileExists(atPath: url.path(percentEncoded: false)))
  }

  @Test func deleteMissingSucceeds() throws {
    let url = Self.tempDirectory().appending(path: "glance/follows.json")
    try GroupFiles.delete(at: url)
  }

  // MARK: Atomicity

  @Test func concurrentReaderOnlySeesCompleteValues() async throws {
    let dir = Self.tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appending(path: GroupPaths.mirror)
    // Two values of different sizes, so a torn write would show up as undecodable or a third value.
    let a = Self.mirror(nickname: "Example")
    let b = Self.mirror(nickname: String(repeating: "Long example nickname ", count: 200))
    let dataA = try GroupFiles.encode(a)
    let dataB = try GroupFiles.encode(b)
    try GroupFiles.write(dataA, to: url)

    let done = Flag()
    let reader = Task.detached { () -> (reads: Int, bad: Int) in
      var reads = 0
      var bad = 0
      while !done.isSet {
        let value = GroupFiles.read(GroupMirror.self, at: url).value
        reads += 1
        if value != a && value != b { bad += 1 }
      }
      return (reads, bad)
    }
    for index in 0..<200 {
      try GroupFiles.write(index.isMultiple(of: 2) ? dataB : dataA, to: url)
    }
    done.set()
    let result = await reader.value
    #expect(result.reads > 0)
    #expect(result.bad == 0)
  }
}

/// A thread-safe one-way flag for the concurrency test.
private final class Flag: @unchecked Sendable {
  private let lock = NSLock()
  private var value = false
  var isSet: Bool { lock.withLock { value } }
  func set() { lock.withLock { value = true } }
}
