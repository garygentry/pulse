import Foundation
import PulseKit

/// Locates the repository's committed `contract/` directory and reads fixtures from it in place.
///
/// Shared by `PulseMock` (to serve fixtures) and by `PulseKitTests` / `PulseMockTests` (to iterate the index).
/// Nothing is copied into the iOS tree, so a fixture change is exercised by the next test run.
///
/// Location order:
/// 1. `PULSE_CONTRACT_DIR`, when set. Every `.xctestplan` sets it. When the variable is set but does not hold
///    `index.json`, location **fails**; it never falls back, so a misconfigured test plan is caught instead of masked.
/// 2. Otherwise, walking up from `filePath` to the first directory that contains `contract/index.json`. This covers
///    `swift test` and `swift run pulse-mock`, which have no test plan.
///
/// Value type; immutable; `Sendable`. Every read hits the file system (no caching) except where a caller keeps the
/// result, as `MockServer` does at start.
public struct FixtureCatalog: Sendable, Hashable {
  /// The environment variable that names the contract directory.
  public static let environmentKey = "PULSE_CONTRACT_DIR"
  /// The index format this catalog understands (`contract/index.json` `formatVersion`).
  public static let supportedFormatVersion = 1

  /// How the root was found. `FixtureCatalogTests` asserts `.environment` whenever the variable is set.
  public enum Source: String, Sendable, Hashable {
    /// From `PULSE_CONTRACT_DIR`.
    case environment
    /// From walking up the source tree from `#filePath`.
    case walkUp
    /// Passed explicitly (`init(root:)`, `--contract-dir`).
    case explicit
  }

  /// The `contract/` directory, standardised with symlinks resolved. Always contains `index.json`.
  public let resolvedRoot: URL
  /// How `resolvedRoot` was found.
  public let source: Source

  init(uncheckedRoot: URL, source: Source) {
    self.resolvedRoot = uncheckedRoot
    self.source = source
  }

  /// Uses an explicit `contract/` directory (for `pulse-mock --contract-dir` and tests).
  /// - Throws: `FixtureCatalogError.indexMissing` when `root/index.json` does not exist.
  public init(root: URL) throws(FixtureCatalogError) {
    let resolved = root.standardizedFileURL.resolvingSymlinksInPath()
    guard FileManager.default.fileExists(atPath: resolved.appending(path: "index.json").path) else {
      throw .indexMissing(root: root.path)
    }
    self.init(uncheckedRoot: resolved, source: .explicit)
  }

  /// Locates `contract/` by the order above.
  /// - Parameters:
  ///   - environment: Defaults to the process environment; tests inject a dictionary.
  ///   - filePath: The walk-up start. Defaults to the caller's `#filePath`, which is inside the repository for every
  ///     caller (test files, `pulse-mock/main.swift`).
  /// - Throws: `.environmentPathInvalid` (variable set, no `index.json`; no fallback), `.notFound` (walk-up failed).
  public static func locate(
    environment: [String: String] = ProcessInfo.processInfo.environment,
    filePath: String = #filePath
  ) throws(FixtureCatalogError) -> FixtureCatalog {
    let fm = FileManager.default
    if let value = environment[environmentKey], !value.isEmpty {
      let root = URL(fileURLWithPath: value, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
      guard fm.fileExists(atPath: root.appending(path: "index.json").path) else {
        throw .environmentPathInvalid(value: value)  // also catches an unexpanded "$(SRCROOT)/../../contract"
      }
      return FixtureCatalog(uncheckedRoot: root, source: .environment)
    }
    var dir = URL(fileURLWithPath: filePath).deletingLastPathComponent().standardizedFileURL
    for _ in 0..<32 {
      let candidate = dir.appending(path: "contract", directoryHint: .isDirectory)
      if fm.fileExists(atPath: candidate.appending(path: "index.json").path) {
        return FixtureCatalog(uncheckedRoot: candidate.resolvingSymlinksInPath(), source: .walkUp)
      }
      let parent = dir.deletingLastPathComponent()
      if parent.path == dir.path { break }
      dir = parent
    }
    throw .notFound(startedFrom: filePath)
  }

  /// Decodes `index.json`.
  /// - Throws: `.indexUnreadable`, `.indexUndecodable`, `.unsupportedFormatVersion`.
  public func index() throws(FixtureCatalogError) -> FixtureIndex {
    let url = resolvedRoot.appending(path: "index.json")
    let data: Data
    do { data = try Data(contentsOf: url) } catch {
      throw .indexUnreadable(path: url.path, reason: error.localizedDescription)
    }
    // Check the format version first, so a new format reports as unsupported rather than undecodable.
    struct VersionOnly: Decodable { let formatVersion: Int }
    if let version = try? JSONDecoder().decode(VersionOnly.self, from: data).formatVersion,
       version != Self.supportedFormatVersion {
      throw .unsupportedFormatVersion(version)
    }
    do { return try JSONDecoder().decode(FixtureIndex.self, from: data) } catch {
      throw .indexUndecodable(reason: Self.describe(error))
    }
  }

  /// `index().fixtures`, in index order.
  public func entries() throws(FixtureCatalogError) -> [FixtureEntry] { try index().fixtures }

  /// `locate().entries()`. The form used by parameterised tests:
  /// `@Test(arguments: try FixtureCatalog.entries()) func decodes(_ entry: FixtureEntry) throws { … }`.
  /// A throw at argument evaluation is reported by Swift Testing as a failure carrying `description`.
  public static func entries(filePath: String = #filePath) throws(FixtureCatalogError) -> [FixtureEntry] {
    try locate(filePath: filePath).entries()
  }

  /// The bytes of a fixture, by its index `path` (relative to `resolvedRoot`, e.g. `fixtures/session/typical.json`).
  /// - Throws: `.pathOutsideRoot` for an absolute path or one containing `..`; `.fixtureMissing` when absent.
  public func data(at relativePath: String) throws(FixtureCatalogError) -> Data {
    guard !relativePath.hasPrefix("/"), !relativePath.split(separator: "/").contains("..") else {
      throw .pathOutsideRoot(relativePath)
    }
    let url = resolvedRoot.appending(path: relativePath)
    guard FileManager.default.fileExists(atPath: url.path) else { throw .fixtureMissing(path: relativePath) }
    do { return try Data(contentsOf: url) } catch {
      throw .indexUnreadable(path: url.path, reason: error.localizedDescription)
    }
  }

  /// `data(at: entry.path)`.
  public func data(for entry: FixtureEntry) throws(FixtureCatalogError) -> Data { try data(at: entry.path) }

  /// The single entry with this operation, kind and scenario.
  /// - Throws: `.noEntry` when none matches, `.ambiguousEntry` when more than one does.
  public func entry(operation: String, kind: FixtureKind, scenario: String) throws(FixtureCatalogError)
    -> FixtureEntry
  {
    let matches = try entries().filter {
      $0.operation == operation && $0.kind == .known(kind) && $0.scenario == scenario
    }
    guard let first = matches.first else {
      throw .noEntry(operation: operation, kind: kind.rawValue, scenario: scenario)
    }
    guard matches.count == 1 else {
      throw .ambiguousEntry(operation: operation, kind: kind.rawValue, scenario: scenario)
    }
    return first
  }

  /// A value-free description of a decoding error: kind and coding path only.
  static func describe(_ error: any Error) -> String {
    func path(_ c: DecodingError.Context) -> String {
      let p = c.codingPath.map { $0.intValue.map { "[\($0)]" } ?? ".\($0.stringValue)" }.joined()
      return p.isEmpty ? "<root>" : p
    }
    switch error as? DecodingError {
    case .typeMismatch(let t, let c)?: return "typeMismatch(\(t)) at \(path(c))"
    case .valueNotFound(let t, let c)?: return "valueNotFound(\(t)) at \(path(c))"
    case .keyNotFound(let k, let c)?: return "keyNotFound(\(k.stringValue)) at \(path(c))"
    case .dataCorrupted(let c)?: return "dataCorrupted at \(path(c))"
    default: return String(describing: type(of: error))
    }
  }
}

/// `contract/index.json`.
public struct FixtureIndex: Codable, Sendable, Hashable {
  /// Must equal `FixtureCatalog.supportedFormatVersion`.
  public let formatVersion: Int
  /// The contract version the fixtures were generated for.
  public let contract: ContractVersion
  /// Every fixture, in index order.
  public let fixtures: [FixtureEntry]
}

/// One `index.json` entry. Every field the index defines (CONTRACT.md "Fixtures"), and no others.
public struct FixtureEntry: Codable, Sendable, Hashable, CustomStringConvertible {
  /// Relative to the contract root, e.g. `fixtures/handshake/client-too-old.json`.
  public let path: String
  /// The fixture directory, e.g. `history-target`.
  public let group: String
  /// The operation key, e.g. `GET /api/overview`, `SSE /api/events`, `handshake`, `connect-link`, `GET /api/*`,
  /// or a push key. Kept as `String` because `push-payload` is not an HTTP operation and has no `ContractOperation`.
  public let operation: String
  /// E.g. `typical`, `error-not-ready`, `stream-typical`.
  public let scenario: String
  /// What the file holds. Open, so an unknown kind fails one test case, not the whole index decode.
  public let kind: OpenEnum<FixtureKind>
  /// HTTP status for `response` and `error` fixtures; `nil` otherwise.
  public let status: Int?
  /// Whether a conforming client must accept or reject the fixture. Closed: a new value fails decoding loudly.
  public let expect: FixtureExpectation
  /// Internal to the web client; ignored here, decoded so the struct mirrors the index.
  public let webValidator: String?
  /// Handshake fixtures only: the client requirement (`{major, minMinor}`).
  public let client: ContractRequirement?
  /// Handshake fixtures only: `compatible`, `server-too-old` or `client-too-old`.
  public let expectedOutcome: String?
  /// Rejecting connect-link fixtures (`not-https`, …) and rejecting request fixtures (an error code).
  public let rejection: String?

  /// `ContractOperation(rawValue: operation)`; `nil` for `push-payload`.
  public var contractOperation: ContractOperation? { ContractOperation(rawValue: operation) }
  /// `"<group>/<scenario> (<kind>)"`, used as the parameterised test-case name.
  public var description: String { "\(group)/\(scenario) (\(kind.rawValue))" }
}

/// `index.json` `kind` values (CONTRACT.md "Fixtures").
public enum FixtureKind: String, CaseIterable, Sendable, Hashable {
  case response, error, event, stream, handshake
  case connectLink = "connect-link"
  case request, payload
  /// A cross-implementation parity table (`default-silence-scope`): `{cases: [{name, labels, expected}]}`.
  case parity
}

/// `index.json` `expect` values.
public enum FixtureExpectation: String, Codable, Sendable, Hashable { case accept, reject }

/// Why the catalog could not locate or read fixtures. `description` is the test-failure message and names the fix.
public enum FixtureCatalogError: Error, Sendable, Hashable, CustomStringConvertible {
  /// `PULSE_CONTRACT_DIR` is set but `<value>/index.json` does not exist (no fallback by design).
  case environmentPathInvalid(value: String)
  /// No ancestor of `startedFrom` contains `contract/index.json`.
  case notFound(startedFrom: String)
  /// An explicit root has no `index.json`.
  case indexMissing(root: String)
  /// `index.json` exists but could not be read.
  case indexUnreadable(path: String, reason: String)
  /// `index.json` is not valid for `FixtureIndex`; `reason` is the `DecodingError` coding path and kind.
  case indexUndecodable(reason: String)
  /// `formatVersion` is not `supportedFormatVersion`.
  case unsupportedFormatVersion(Int)
  /// The index lists a file that is missing on disk.
  case fixtureMissing(path: String)
  /// A requested path is absolute or contains `..`.
  case pathOutsideRoot(String)
  /// No entry for `(operation, kind, scenario)`.
  case noEntry(operation: String, kind: String, scenario: String)
  /// More than one entry for `(operation, kind, scenario)`.
  case ambiguousEntry(operation: String, kind: String, scenario: String)

  public var description: String {
    switch self {
    case .environmentPathInvalid(let value):
      "PULSE_CONTRACT_DIR is set to '\(value)' but '\(value)/index.json' does not exist. Fix environmentVariableEntries in the .xctestplan. FixtureCatalog never falls back when the variable is set."
    case .notFound(let start):
      "Could not find contract/index.json in any parent of '\(start)'. Run from inside the repository or set PULSE_CONTRACT_DIR to its contract/ directory."
    case .indexMissing(let root):
      "'\(root)' has no index.json. Pass the repository's contract/ directory."
    case .indexUnreadable(let path, let reason):
      "Could not read '\(path)': \(reason)."
    case .indexUndecodable(let reason):
      "contract/index.json does not match FixtureIndex: \(reason). The index format may have changed; update FixtureEntry."
    case .unsupportedFormatVersion(let n):
      "contract/index.json formatVersion \(n) is not supported (expected \(FixtureCatalog.supportedFormatVersion))."
    case .fixtureMissing(let path):
      "Fixture '\(path)' is listed in contract/index.json but missing on disk. Run 'bun run contract:gen' and commit contract/**."
    case .pathOutsideRoot(let p):
      "Fixture path '\(p)' is outside the contract directory."
    case .noEntry(let operation, let kind, let scenario):
      "contract/index.json has no \(kind) fixture for '\(operation)' scenario '\(scenario)'. PulseMock needs it."
    case .ambiguousEntry(let operation, let kind, let scenario):
      "contract/index.json has more than one \(kind) fixture for '\(operation)' scenario '\(scenario)'."
    }
  }
}
