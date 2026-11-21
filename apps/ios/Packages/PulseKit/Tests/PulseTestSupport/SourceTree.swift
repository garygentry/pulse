import Foundation

/// Read-only access to the `apps/ios` source tree for source scans.
public enum SourceTree {
  public enum Failure: Error, CustomStringConvertible {
    case rootNotFound(startedFrom: String)
    case unreadable(String)
    public var description: String {
      switch self {
      case .rootNotFound(let p): "Could not find apps/ios (a directory containing Pulse.xcodeproj) above '\(p)'"
      case .unreadable(let p): "Could not read '\(p)'"
      }
    }
  }

  /// The `apps/ios` directory.
  public static func root(filePath: String = #filePath) throws -> URL {
    var dir = URL(fileURLWithPath: filePath).deletingLastPathComponent()
    for _ in 0..<32 {
      if FileManager.default.fileExists(atPath: dir.appending(path: "Pulse.xcodeproj").path) { return dir }
      let parent = dir.deletingLastPathComponent()
      if parent.path == dir.path { break }
      dir = parent
    }
    throw Failure.rootNotFound(startedFrom: filePath)
  }

  /// Contents of a file, by path relative to `apps/ios`.
  public static func read(_ relativePath: String, filePath: String = #filePath) throws -> String {
    let url = try root(filePath: filePath).appending(path: relativePath)
    guard let text = try? String(contentsOf: url, encoding: .utf8) else { throw Failure.unreadable(relativePath) }
    return text
  }

  /// Every `*.swift` file under a directory relative to `apps/ios`, sorted, as (relative path, contents).
  public static func swiftFiles(under relativeDirectory: String, filePath: String = #filePath) throws -> [(path: String, text: String)] {
    let base = try root(filePath: filePath)
    let dir = base.appending(path: relativeDirectory)
    guard let walker = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else {
      throw Failure.unreadable(relativeDirectory)
    }
    var result: [(String, String)] = []
    for case let url as URL in walker where url.pathExtension == "swift" {
      guard let text = try? String(contentsOf: url, encoding: .utf8) else { throw Failure.unreadable(url.path) }
      result.append((String(url.path.dropFirst(base.path.count + 1)), text))
    }
    return result.sorted { $0.0 < $1.0 }
  }

  /// `(lineNumber, moduleName)` for every import declaration in `text`, including attributed and kind-qualified
  /// imports (`@testable import X`, `import struct X.Y`). Lines inside `#if` blocks count.
  public static func imports(in text: String) -> [(line: Int, module: String)] {
    let pattern = /^\s*(?:@\w+(?:\([^)]*\))?\s+)*import\s+(?:(?:struct|class|enum|protocol|func|var|let|typealias)\s+)?([A-Za-z_][A-Za-z0-9_]*)/
    return text.split(separator: "\n", omittingEmptySubsequences: false).enumerated().compactMap { i, line in
      line.firstMatch(of: pattern).map { (i + 1, String($0.1)) }
    }
  }
}
