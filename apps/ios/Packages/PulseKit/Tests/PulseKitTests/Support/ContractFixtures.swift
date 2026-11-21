import Foundation

/// Minimal read access to the committed `contract/` directory for model decode tests.
///
/// Uses `PULSE_CONTRACT_DIR` when set (the test plans set it), otherwise walks up from this file to the
/// repository's `contract/` directory (`swift test`).
enum ContractFixtures {
  struct Entry: Decodable, Sendable, CustomStringConvertible {
    let group: String
    let kind: String
    let operation: String
    let path: String
    let scenario: String
    let status: Int?
    let expect: String
    var description: String { "\(group)/\(scenario) (\(kind))" }
  }

  private struct Index: Decodable { let fixtures: [Entry] }

  enum Failure: Error, CustomStringConvertible {
    case notFound(String)
    var description: String {
      switch self { case .notFound(let s): "contract directory not found: \(s)" }
    }
  }

  static func directory(filePath: String = #filePath) throws -> URL {
    if let env = ProcessInfo.processInfo.environment["PULSE_CONTRACT_DIR"], !env.isEmpty {
      let url = URL(fileURLWithPath: env).standardizedFileURL
      guard FileManager.default.fileExists(atPath: url.appending(path: "index.json").path) else {
        throw Failure.notFound("PULSE_CONTRACT_DIR=\(env) has no index.json")
      }
      return url
    }
    var dir = URL(fileURLWithPath: filePath).deletingLastPathComponent()
    for _ in 0..<32 {
      let candidate = dir.appending(path: "contract")
      if FileManager.default.fileExists(atPath: candidate.appending(path: "index.json").path) { return candidate }
      let parent = dir.deletingLastPathComponent()
      if parent.path == dir.path { break }
      dir = parent
    }
    throw Failure.notFound("no contract/index.json above \(filePath)")
  }

  static func entries() throws -> [Entry] {
    let data = try Data(contentsOf: directory().appending(path: "index.json"))
    return try JSONDecoder().decode(Index.self, from: data).fixtures
  }

  static func data(_ relativePath: String) throws -> Data {
    try Data(contentsOf: directory().appending(path: relativePath))
  }

  static func decode<T: Decodable>(_ type: T.Type, _ relativePath: String) throws -> T {
    try JSONDecoder().decode(type, from: data(relativePath))
  }
}
