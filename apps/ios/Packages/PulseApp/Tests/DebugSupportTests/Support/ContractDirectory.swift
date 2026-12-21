import Foundation
import PulseTestSupport

/// The contract directory for fixture tests: `PULSE_CONTRACT_DIR` when the test plan sets it, else the repository's
/// `contract/` found from the source tree (host `swift test`).
enum ContractDirectory {
  static func environment() throws -> [String: String] {
    if let value = ProcessInfo.processInfo.environment["PULSE_CONTRACT_DIR"], !value.isEmpty {
      return ["PULSE_CONTRACT_DIR": value]
    }
    let root = try SourceTree.root().appending(path: "../../contract").standardizedFileURL
    return ["PULSE_CONTRACT_DIR": root.path]
  }

  /// The decoded `index.json`'s push-payload entries as (scenario, path).
  static func pushPayloadEntries(root: URL) throws -> [(scenario: String, path: String)] {
    try payloadEntries(root: root, operation: "push-payload")
  }

  /// The decoded `index.json`'s payload entries of `operation` as (scenario, path).
  static func payloadEntries(root: URL, operation: String) throws -> [(scenario: String, path: String)] {
    let data = try Data(contentsOf: root.appending(path: "index.json"))
    let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    let entries = object?["fixtures"] as? [[String: Any]] ?? []
    return entries.compactMap { entry in
      guard entry["operation"] as? String == operation, entry["kind"] as? String == "payload",
            let scenario = entry["scenario"] as? String, let path = entry["path"] as? String
      else { return nil }
      return (scenario, path)
    }
  }

  static func object(root: URL, path: String) throws -> NSDictionary {
    let data = try Data(contentsOf: root.appending(path: path))
    return try JSONSerialization.jsonObject(with: data) as? NSDictionary ?? [:]
  }
}
