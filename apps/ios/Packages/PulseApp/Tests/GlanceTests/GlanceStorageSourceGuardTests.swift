import Foundation
import PulseTestSupport
import Testing

/// Single-writer pins for the app-group container.
///
/// Protects: in `Sources/Glance`, `writeMirror(`/`writeFollows(` are called only from `MirrorPublisher.swift`,
/// `writeAppSnapshot(` only from `SnapshotPublisher.swift`, and `GroupFiles.write(` only from `GroupStore.swift`; the
/// widget-owned paths are named only by `GroupStore.swift`; Glance calls no `ConnectionStore` mutation except
/// `recordHandshake`, `setHandshakeCredentialProvider` and `register(removalParticipant:)`; the notification service
/// extension never writes a group file; the widget extension never writes an app-owned file; `writeRefreshRecord(` is
/// called only from `PulseWidgets/WidgetRefreshRecorder.swift` (its declaration in `GlanceGroupFiles` excepted).
///
/// Non-goals: indirect calls through renamed variables or reflection; comment lines are ignored.
@Suite("Glance storage source guards")
struct GlanceStorageSourceGuardTests {
  static let glance = "Packages/PulseApp/Sources/Glance"

  /// Code lines only (whole-line `//` comments dropped), as (file name, line).
  static func codeLines(under directory: String) throws -> [(file: String, line: String)] {
    try SourceTree.swiftFiles(under: directory).flatMap { file in
      let name = URL(fileURLWithPath: file.path).lastPathComponent
      return file.text.split(separator: "\n").map(String.init)
        .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
        .map { (name, $0) }
    }
  }

  /// Files whose code calls `needle` (declarations `func <needle>` excluded).
  static func callers(of needle: String, under directory: String) throws -> Set<String> {
    Set(try codeLines(under: directory)
      .filter { $0.line.contains(needle) && !$0.line.contains("func \(needle)") }
      .map(\.file))
  }

  @Test("The scan reads Sources/Glance")
  func scanReaches() throws {
    let names = Set(try SourceTree.swiftFiles(under: Self.glance).map { URL(fileURLWithPath: $0.path).lastPathComponent })
    #expect(names.isSuperset(of: ["GroupStore.swift", "MirrorPublisher.swift", "SnapshotPublisher.swift"]))
  }

  @Test("Mirror and follows writes come only from MirrorPublisher")
  func mirrorWriter() throws {
    #expect(try Self.callers(of: "writeMirror(", under: Self.glance) == ["MirrorPublisher.swift"])
    #expect(try Self.callers(of: "writeFollows(", under: Self.glance) == ["MirrorPublisher.swift"])
  }

  @Test("App snapshot writes come only from SnapshotPublisher")
  func snapshotWriter() throws {
    #expect(try Self.callers(of: "writeAppSnapshot(", under: Self.glance) == ["SnapshotPublisher.swift"])
  }

  @Test("GroupFiles.write is called only by GroupStore")
  func groupFilesWriter() throws {
    #expect(try Self.callers(of: "GroupFiles.write(", under: Self.glance).isSubset(of: ["GroupStore.swift"]))
  }

  @Test("Widget-owned paths are named only by GroupStore")
  func widgetPaths() throws {
    for needle in ["cache/widget", "widget-refresh"] {
      let files = Set(try SourceTree.swiftFiles(under: Self.glance)
        .filter { $0.text.contains(needle) }
        .map { URL(fileURLWithPath: $0.path).lastPathComponent })
      #expect(files.isSubset(of: ["GroupStore.swift"]), "\(needle) named in \(files.sorted())")
    }
  }

  @Test("Glance calls no ConnectionStore mutation except the three allowed")
  func noStoreMutation() throws {
    let source = try SourceTree.swiftFiles(under: "Packages/PulseApp/Sources/ConnectionStore").map(\.text)
      .joined(separator: "\n")
    let declared = Set(source.matches(of: /\n  public func (\w+)\(/).map { String($0.1) })
    #expect(declared.contains("switchTo") && declared.contains("remove"), "public API scan found nothing")
    let readers: Set<String> = ["server", "capabilities", "makeClient", "identityChanged"]
    let allowed: Set<String> = ["recordHandshake", "setHandshakeCredentialProvider", "register"]
    let forbidden = declared.subtracting(readers).subtracting(allowed)
    let violations = try Self.codeLines(under: Self.glance).filter { entry in
      forbidden.contains { entry.line.contains("store.\($0)(") && !entry.line.contains("groupStore.\($0)(") }
    }
    #expect(violations.isEmpty, "\(violations.map { "\($0.file): \($0.line)" })")
  }

  @Test("The notification service extension writes no group file")
  func notificationServiceWritesNothing() throws {
    let lines = try Self.codeLines(under: "PulseNotificationService")
    #expect(!lines.contains { $0.line.contains("GroupFiles.write(") })
  }

  @Test("The widget extension writes no app-owned file")
  func widgetsWriteNoAppFile() throws {
    let lines = try Self.codeLines(under: "PulseWidgets")
    for needle in ["mirror.json", "follows.json", "cache/app", "GroupPaths.mirror", "GroupPaths.follows",
                   "writeMirror(", "writeFollows(", "writeAppSnapshot("] {
      #expect(!lines.contains { $0.line.contains(needle) }, "PulseWidgets names \(needle)")
    }
  }

  @Test("Only the widget extension's recorder writes refresh records")
  func refreshRecordWriter() throws {
    var callers = Set(try Self.callers(of: "writeRefreshRecord(", under: "PulseWidgets").map { "PulseWidgets/\($0)" })
    for sources in ["Packages/PulseApp/Sources", "Packages/PulseKit/Sources"] {
      callers.formUnion(try Self.callers(of: "writeRefreshRecord(", under: sources).map { "\(sources)/\($0)" })
    }
    #expect(callers == ["PulseWidgets/WidgetRefreshRecorder.swift"])
  }
}
