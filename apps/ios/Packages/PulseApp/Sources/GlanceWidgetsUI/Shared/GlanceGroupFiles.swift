import Foundation
import GlanceCore

/// Extension-side access to the app-group container. Reads the mirror and both caches; writes only the files the
/// widget extension owns (`cache/widget/<key>.json` and `widget-refresh/<kind>.json`). Every encode, decode and write
/// goes through `GroupFiles`, so both sides of the container share one codec.
public struct GlanceGroupFiles: Sendable {
  /// The container root (the app-group directory; relative paths come from `GroupPaths`).
  public let root: URL

  /// Access to the container at `root`.
  public init(root: URL) {
    self.root = root
  }

  /// Nil when the container is unavailable (no group id, no entitlement, and no DEBUG fallback).
  public static func live() -> GlanceGroupFiles? {
    GroupContainer.resolve(groupIdentifier: GroupContainer.groupIdentifier()).map { GlanceGroupFiles(root: $0.url) }
  }

  /// The mirror, or nil when missing, unreadable, or of an unknown `formatVersion`.
  public func readMirror() -> GroupMirror? {
    GroupFiles.read(GroupMirror.self, at: url(GroupPaths.mirror)).value
  }

  /// Both caches for `server`; each nil on the same conditions as `readMirror()`.
  public func readSnapshots(for server: GlanceServerKey) -> (app: GlanceSnapshot?, widget: GlanceSnapshot?) {
    (app: GroupFiles.read(GlanceSnapshot.self, at: url(GroupPaths.cache(.app, server: server))).value,
     widget: GroupFiles.read(GlanceSnapshot.self, at: url(GroupPaths.cache(.widget, server: server))).value)
  }

  /// Atomic write of a widget-written snapshot. `.wrongWriter` for an `.app` snapshot.
  public func writeWidgetSnapshot(_ snapshot: GlanceSnapshot) throws(GlanceGroupFileError) {
    guard snapshot.writer == .widget else { throw .wrongWriter }
    try write(snapshot, to: url(GroupPaths.cache(.widget, server: snapshot.server)))
  }

  /// The refresh record of `kind`, or nil for an invalid kind, a missing file, an unknown `formatVersion` or bytes
  /// that do not decode.
  public func readRefreshRecord(kind: String) -> WidgetRefreshRecord? {
    guard let path = GroupPaths.widgetRefresh(kind: kind) else { return nil }
    return GroupFiles.read(WidgetRefreshRecord.self, at: url(path)).value
  }

  /// Atomic write of a refresh record. `.invalidKind` (and no file) when `record.kind` is not a valid kind.
  public func writeRefreshRecord(_ record: WidgetRefreshRecord) throws(GlanceGroupFileError) {
    guard let path = GroupPaths.widgetRefresh(kind: record.kind) else { throw .invalidKind }
    try write(record, to: url(path))
  }

  private func url(_ relative: String) -> URL {
    root.appending(path: relative)
  }

  private func write<T: GroupVersionedFile>(_ value: T, to url: URL) throws(GlanceGroupFileError) {
    let data: Data
    do {
      data = try GroupFiles.encode(value)
    } catch {
      throw .encode
    }
    do {
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
        attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
    } catch {
      throw .createDirectory
    }
    do {
      try GroupFiles.write(data, to: url)
    } catch {
      throw .write
    }
  }
}

/// Why a container write failed. Logged, never shown; rendering proceeds from memory.
public enum GlanceGroupFileError: Error, Sendable, Equatable {
  /// Encoding failed (a programmer error).
  case encode
  /// The parent directory could not be created.
  case createDirectory
  /// The atomic write failed.
  case write
  /// A `writer == .app` snapshot was passed (programmer error).
  case wrongWriter
  /// The record's kind is not a valid widget kind, so no file name exists for it.
  case invalidKind
}
