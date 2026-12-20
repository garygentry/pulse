import Foundation
import GlanceCore
import OSLog
import PulseKit

/// The app's only access to the app-group container. Serialises every app-side file operation.
///
/// Concurrency: `actor`. Single writer: it offers writes only for the files the app owns (`mirror.json`,
/// `follows.json`, `cache/app/*`), and never for files the widget extension owns (`cache/widget/*` and the per-kind
/// refresh records). It may delete any per-server cache. No path or file content is ever logged.
public actor GroupStore {
  /// `<container>/glance`.
  public nonisolated let root: URL
  /// How the container was found (for diagnostics).
  public nonisolated let resolution: GroupContainer.Resolution

  private nonisolated let container: URL
  private static let log = Logger.pulse(.glance)

  /// Production: resolves the container from `bundle`. Nil (with one `glance.group.unavailable` fault log) when no
  /// group id is configured or no container resolves.
  public static func live(bundle: Bundle = .main) -> GroupStore? {
    guard let groupID = GroupContainer.groupIdentifier(bundle: bundle) else {
      log.fault("glance.group.unavailable kind=\("noGroupID", privacy: .public)")
      return nil
    }
    guard let resolution = GroupContainer.resolve(groupIdentifier: groupID) else {
      log.fault("glance.group.unavailable kind=\("noContainer", privacy: .public)")
      return nil
    }
    return GroupStore(resolution: resolution)
  }

  /// Tests: a store rooted at `resolution.url/glance` (a temporary directory).
  public init(resolution: GroupContainer.Resolution) {
    self.resolution = resolution
    self.container = resolution.url
    self.root = resolution.url.appending(path: GroupPaths.root, directoryHint: .isDirectory)
  }

  // MARK: Writes (app-owned files only)

  /// Writes `glance/mirror.json`.
  public func writeMirror(_ mirror: GroupMirror) throws(GroupFileError) {
    try GroupFiles.write(GroupFiles.encode(mirror), to: url(GroupPaths.mirror))
  }

  /// Writes `glance/follows.json`.
  public func writeFollows(_ follows: FollowsMirror) throws(GroupFileError) {
    try GroupFiles.write(GroupFiles.encode(follows), to: url(GroupPaths.follows))
  }

  /// Writes `glance/cache/app/<key>.json`. `snapshot.writer` must be `.app` (a precondition in DEBUG; Release
  /// rewrites it to `.app`).
  public func writeAppSnapshot(_ snapshot: GlanceSnapshot) throws(GroupFileError) {
    assert(snapshot.writer == .app, "GroupStore writes only app snapshots")
    var owned = snapshot
    owned.writer = .app
    try GroupFiles.write(GroupFiles.encode(owned), to: url(GroupPaths.cache(.app, server: owned.server)))
  }

  // MARK: Reads

  /// `glance/mirror.json`, or nil when missing, of an unknown version or undecodable.
  public func readMirror() -> GroupMirror? {
    read(GroupMirror.self, GroupPaths.mirror, file: "mirror")
  }

  /// `glance/follows.json`, or nil when missing, of an unknown version or undecodable.
  public func readFollows() -> FollowsMirror? {
    read(FollowsMirror.self, GroupPaths.follows, file: "follows")
  }

  /// Both caches for one server (diagnostics, tests). Each is nil when missing, of an unknown version or
  /// undecodable.
  public func readSnapshots(for key: GlanceServerKey) -> (app: GlanceSnapshot?, widget: GlanceSnapshot?) {
    (read(GlanceSnapshot.self, GroupPaths.cache(.app, server: key), file: "appCache"),
     read(GlanceSnapshot.self, GroupPaths.cache(.widget, server: key), file: "widgetCache"))
  }

  // MARK: Deletes

  /// Deletes `cache/app/<key>.json` and `cache/widget/<key>.json`. Returns the number of failed deletes (0 or more);
  /// each failure is logged. A missing file is success.
  @discardableResult
  public func deleteCaches(for key: GlanceServerKey) -> Int {
    var failures = 0
    for writer in [GlanceSnapshot.Writer.app, .widget] {
      if !delete(url(GroupPaths.cache(writer, server: key)), writer: writer) { failures += 1 }
    }
    return failures
  }

  /// Deletes every `cache/app/*.json` and `cache/widget/*.json` whose stem is not a UUID in `keeping`. Files that are
  /// not `<UUID>.json` are deleted too. Touches nothing outside the two cache directories. Returns the number of
  /// failed deletes.
  @discardableResult
  public func sweepOrphanCaches(keeping: Set<GlanceServerKey>) -> Int {
    var failures = 0
    for writer in [GlanceSnapshot.Writer.app, .widget] {
      let directory = url(GroupPaths.cacheDirectory(writer))
      let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))) ?? []
      for name in names where !Self.isKept(name, keeping: keeping) {
        if !delete(directory.appending(path: name), writer: writer) { failures += 1 }
      }
    }
    return failures
  }

  // MARK: Private

  private func url(_ relative: String) -> URL {
    container.appending(path: relative)
  }

  static func isKept(_ name: String, keeping: Set<GlanceServerKey>) -> Bool {
    guard name.hasSuffix(".json"), let key = GlanceServerKey(validating: String(name.dropLast(5))) else {
      return false
    }
    return keeping.contains(key)
  }

  private func read<T: GroupVersionedFile>(_ type: T.Type, _ relative: String, file: StaticString) -> T? {
    let result = GroupFiles.read(type, at: url(relative))
    let name = "\(file)"
    switch result {
    case .value(let value):
      return value
    case .missing:
      return nil
    case .unknownVersion:
      Self.log.info(
        "glance.group.read.ignored file=\(name, privacy: .public) reason=\("unknownVersion", privacy: .public)")
      return nil
    case .undecodable:
      Self.log.info(
        "glance.group.read.ignored file=\(name, privacy: .public) reason=\("undecodable", privacy: .public)")
      return nil
    }
  }

  /// True on success (including a missing file).
  private func delete(_ target: URL, writer: GlanceSnapshot.Writer) -> Bool {
    do {
      try GroupFiles.delete(at: target)
      return true
    } catch {
      let kind = writer == .app ? "appCache" : "widgetCache"
      let code: Int
      switch error {
      case .deleteFailed(let c), .writeFailed(let c): code = c
      case .containerUnavailable, .encodeFailed: code = 0
      }
      Self.log.error("glance.group.delete.failed file=\(kind, privacy: .public) code=\(code, privacy: .public)")
      return false
    }
  }
}

/// The app-group state for diagnostics. Carries no paths.
public enum GlanceStorageStatus: Sendable, Equatable {
  /// No container resolved: every publisher runs and writes nothing.
  case unavailable
  /// The container resolved.
  /// - Parameters:
  ///   - resolution: the resolution kind (`entitlement`, `debugEnvironment` or `debugSimulatorShared`).
  ///   - lastMirrorError: the last failed mirror write, or nil after a success.
  ///   - lastSnapshotError: the last failed app-cache write, or nil after a success.
  case ok(resolution: String, lastMirrorError: GroupFileError?, lastSnapshotError: GroupFileError?)
}
