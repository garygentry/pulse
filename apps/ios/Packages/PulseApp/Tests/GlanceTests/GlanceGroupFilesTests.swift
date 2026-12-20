import Foundation
import GlanceCore
import GlanceWidgetsUI
import PulseKit
import Testing

@Suite struct GlanceGroupFilesTests {
  typealias S = GroupStoreTests

  static func make() -> (GlanceGroupFiles, URL) {
    let dir = FileManager.default.temporaryDirectory
      .appending(path: "GlanceGroupFilesTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    return (GlanceGroupFiles(root: dir), dir)
  }

  static func record(kind: String = GlanceWidgetKind.home.rawValue) -> WidgetRefreshRecord {
    WidgetRefreshRecord(kind: kind).recording(
      WidgetRefreshRecord.Entry(selection: .pinned(S.key), server: S.key, lastRefreshAt: S.t0,
                                lastState: .current, dataFetchedAt: S.t0))
  }

  @Test func readsTheMirror() throws {
    let (files, dir) = Self.make()
    defer { try? FileManager.default.removeItem(at: dir) }
    #expect(files.readMirror() == nil)
    try GroupFiles.write(GroupFiles.encode(S.mirror()), to: dir.appending(path: GroupPaths.mirror))
    #expect(files.readMirror() == S.mirror())
  }

  @Test func unknownMirrorVersionReadsAsNil() throws {
    let (files, dir) = Self.make()
    defer { try? FileManager.default.removeItem(at: dir) }
    try GroupFiles.write(Data(#"{"formatVersion":2}"#.utf8), to: dir.appending(path: GroupPaths.mirror))
    #expect(files.readMirror() == nil)
  }

  @Test func readsBothSnapshots() throws {
    let (files, dir) = Self.make()
    defer { try? FileManager.default.removeItem(at: dir) }
    #expect(files.readSnapshots(for: S.key).app == nil)
    #expect(files.readSnapshots(for: S.key).widget == nil)
    try GroupFiles.write(GroupFiles.encode(S.snapshot(writer: .app)),
                         to: dir.appending(path: GroupPaths.cache(.app, server: S.key)))
    try files.writeWidgetSnapshot(S.snapshot(writer: .widget))
    let read = files.readSnapshots(for: S.key)
    #expect(read.app == S.snapshot(writer: .app))
    #expect(read.widget == S.snapshot(writer: .widget))
    #expect(files.readSnapshots(for: S.other).app == nil)
  }

  @Test func wrongWriterIsRefused() {
    let (files, dir) = Self.make()
    defer { try? FileManager.default.removeItem(at: dir) }
    #expect(throws: GlanceGroupFileError.wrongWriter) { try files.writeWidgetSnapshot(S.snapshot(writer: .app)) }
    #expect(!S.exists(GroupPaths.cache(.app, server: S.key), in: dir))
    #expect(!S.exists(GroupPaths.cache(.widget, server: S.key), in: dir))
  }

  @Test func refreshRecordRoundTrip() throws {
    let (files, dir) = Self.make()
    defer { try? FileManager.default.removeItem(at: dir) }
    #expect(files.readRefreshRecord(kind: GlanceWidgetKind.home.rawValue) == nil)
    try files.writeRefreshRecord(Self.record())
    #expect(files.readRefreshRecord(kind: GlanceWidgetKind.home.rawValue) == Self.record())
    #expect(files.readRefreshRecord(kind: GlanceWidgetKind.lock.rawValue) == nil)
    #expect(files.readRefreshRecord(kind: "../mirror") == nil)
  }

  @Test func undecodableOrUnknownRecordReadsAsNil() throws {
    let (files, dir) = Self.make()
    defer { try? FileManager.default.removeItem(at: dir) }
    let path = try #require(GroupPaths.widgetRefresh(kind: GlanceWidgetKind.home.rawValue))
    try GroupFiles.write(Data("not json".utf8), to: dir.appending(path: path))
    #expect(files.readRefreshRecord(kind: GlanceWidgetKind.home.rawValue) == nil)
    var future = Self.record()
    future.formatVersion = 2
    try GroupFiles.write(GroupFiles.encode(future), to: dir.appending(path: path))
    #expect(files.readRefreshRecord(kind: GlanceWidgetKind.home.rawValue) == nil)
  }

  @Test(arguments: ["", ".", "..", "a/b", String(repeating: "x", count: 65)])
  func invalidKindWriteIsRefused(_ kind: String) throws {
    let (files, dir) = Self.make()
    defer { try? FileManager.default.removeItem(at: dir) }
    #expect(throws: GlanceGroupFileError.invalidKind) { try files.writeRefreshRecord(Self.record(kind: kind)) }
    #expect(!FileManager.default.fileExists(atPath: dir.path(percentEncoded: false)))
  }

  @Test func fileBytesEqualTheGroupFilesEncoding() throws {
    let (files, dir) = Self.make()
    defer { try? FileManager.default.removeItem(at: dir) }
    try files.writeRefreshRecord(Self.record())
    let path = try #require(GroupPaths.widgetRefresh(kind: GlanceWidgetKind.home.rawValue))
    #expect(try Data(contentsOf: dir.appending(path: path)) == GroupFiles.encode(Self.record()))
    try files.writeWidgetSnapshot(S.snapshot(writer: .widget))
    #expect(try Data(contentsOf: dir.appending(path: GroupPaths.cache(.widget, server: S.key)))
      == GroupFiles.encode(S.snapshot(writer: .widget)))
  }

  @Test func everyWidgetKindIsAValidRecordKind() {
    for kind in GlanceWidgetKind.allCases {
      #expect(WidgetRefreshRecord.isValidKind(kind.rawValue))
    }
  }
}
