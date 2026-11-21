import Foundation
import Testing
import PulseKit
import PulseMock
import PulseTestSupport

@Suite("Fixture catalog")
struct FixtureCatalogTests {
  /// A fresh empty temporary directory, removed by the caller.
  static func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "fixture-catalog-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  @Test("The process environment decides the source: environment when PULSE_CONTRACT_DIR is set, else walk-up")
  func locateFollowsProcessEnvironment() throws {
    let catalog = try FixtureCatalog.locate()
    if let value = ProcessInfo.processInfo.environment[FixtureCatalog.environmentKey], !value.isEmpty {
      #expect(catalog.source == .environment)
      let expected = URL(fileURLWithPath: value, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
      #expect(catalog.resolvedRoot.path == expected.path)
    } else {
      #expect(catalog.source == .walkUp)
    }
    #expect(FileManager.default.fileExists(atPath: catalog.resolvedRoot.appending(path: "index.json").path))
    #expect(catalog.resolvedRoot.lastPathComponent == "contract")
  }

  @Test("An injected PULSE_CONTRACT_DIR is used, standardised and symlink-resolved")
  func environmentIsUsed() throws {
    let real = try FixtureCatalog.locate().resolvedRoot
    let dir = try Self.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let link = dir.appending(path: "contract-link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
    let catalog = try FixtureCatalog.locate(environment: [FixtureCatalog.environmentKey: link.path + "/./"])
    #expect(catalog.source == .environment)
    #expect(catalog.resolvedRoot.path == real.path)
  }

  @Test("PULSE_CONTRACT_DIR without index.json throws and never falls back")
  func environmentPathInvalidHasNoFallback() throws {
    let dir = try Self.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    #expect(throws: FixtureCatalogError.environmentPathInvalid(value: dir.path)) {
      try FixtureCatalog.locate(environment: [FixtureCatalog.environmentKey: dir.path])
    }
    let unexpanded = "$(SRCROOT)/../../contract"
    #expect(throws: FixtureCatalogError.environmentPathInvalid(value: unexpanded)) {
      try FixtureCatalog.locate(environment: [FixtureCatalog.environmentKey: unexpanded])
    }
  }

  @Test("Without the variable, location walks up from the file path")
  func walkUp() throws {
    let catalog = try FixtureCatalog.locate(environment: [:])
    #expect(catalog.source == .walkUp)
    #expect(try catalog.index().formatVersion == FixtureCatalog.supportedFormatVersion)
  }

  @Test("A walk-up from outside the repository throws notFound")
  func walkUpOutsideRepository() throws {
    let dir = try Self.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let start = dir.appending(path: "x.swift").path
    #expect(throws: FixtureCatalogError.notFound(startedFrom: start)) {
      try FixtureCatalog.locate(environment: [:], filePath: start)
    }
  }

  @Test("An explicit root is used, and one without index.json throws indexMissing")
  func explicitRoot() throws {
    let real = try FixtureCatalog.locate().resolvedRoot
    let catalog = try FixtureCatalog(root: real)
    #expect(catalog.source == .explicit)
    #expect(catalog.resolvedRoot.path == real.path)
    let dir = try Self.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    #expect(throws: FixtureCatalogError.indexMissing(root: dir.path)) { try FixtureCatalog(root: dir) }
  }

  @Test("index() reports format version 1 and the contract version")
  func indexVersion() throws {
    let index = try FixtureCatalog.locate().index()
    #expect(index.formatVersion == 1)
    #expect(index.contract.major >= 1)
    #expect(!index.fixtures.isEmpty)
  }

  @Test("Every index entry's file exists on disk")
  func everyEntryExists() throws {
    let catalog = try FixtureCatalog.locate()
    let entries = try catalog.entries()
    #expect(entries == (try FixtureCatalog.entries()))
    for entry in entries {
      #expect(FileManager.default.fileExists(atPath: catalog.resolvedRoot.appending(path: entry.path).path), "\(entry)")
      #expect(try !catalog.data(for: entry).isEmpty, "\(entry)")
    }
  }

  @Test("Paths outside the root are refused", arguments: ["../x", "fixtures/../../x", "/etc/hosts"])
  func pathOutsideRoot(_ path: String) throws {
    let catalog = try FixtureCatalog.locate()
    #expect(throws: FixtureCatalogError.pathOutsideRoot(path)) { try catalog.data(at: path) }
  }

  @Test("A listed but absent fixture throws fixtureMissing")
  func fixtureMissing() throws {
    let catalog = try FixtureCatalog.locate()
    #expect(throws: FixtureCatalogError.fixtureMissing(path: "fixtures/none/absent.json")) {
      try catalog.data(at: "fixtures/none/absent.json")
    }
  }

  @Test("entry(operation:kind:scenario:) finds one entry, or throws noEntry")
  func entryLookup() throws {
    let catalog = try FixtureCatalog.locate()
    let e = try catalog.entry(operation: "GET /api/session", kind: .response, scenario: "typical")
    #expect(e.path == "fixtures/session/typical.json")
    #expect(e.contractOperation == .session)
    #expect(e.description == "session/typical (response)")
    #expect(throws: FixtureCatalogError.noEntry(operation: "GET /api/session", kind: "response", scenario: "nope")) {
      try catalog.entry(operation: "GET /api/session", kind: .response, scenario: "nope")
    }
  }

  @Test("A different formatVersion is unsupported; a malformed index is undecodable")
  func indexFailures() throws {
    let dir = try Self.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let index = dir.appending(path: "index.json")
    try Data(#"{"formatVersion":2,"contract":{"major":1,"minor":0},"fixtures":[]}"#.utf8).write(to: index)
    #expect(throws: FixtureCatalogError.unsupportedFormatVersion(2)) { try FixtureCatalog(root: dir).index() }
    try Data(#"{"formatVersion":1,"contract":{"major":1},"fixtures":[]}"#.utf8).write(to: index)
    #expect {
      try FixtureCatalog(root: dir).index()
    } throws: { error in
      guard case .indexUndecodable(let reason) = error as? FixtureCatalogError else { return false }
      return reason.contains("minor")
    }
  }

  @Test("FixtureEntry round-trips every index field")
  func entryRoundTrips() throws {
    let catalog = try FixtureCatalog.locate()
    let raw = try #require(
      try JSONSerialization.jsonObject(with: catalog.data(at: "index.json")) as? [String: Any])
    let rawEntries = try #require(raw["fixtures"] as? [[String: Any]])
    let entries = try catalog.entries()
    #expect(rawEntries.count == entries.count)
    let known: Set<String> = [
      "path", "group", "operation", "scenario", "kind", "status", "expect", "webValidator", "client",
      "expectedOutcome", "rejection",
    ]
    for (rawEntry, entry) in zip(rawEntries, entries) {
      #expect(Set(rawEntry.keys).isSubset(of: known), "\(entry) has fields FixtureEntry does not model")
      let again = try JSONDecoder().decode(FixtureEntry.self, from: JSONEncoder().encode(entry))
      #expect(again == entry)
      #expect(entry.status == rawEntry["status"] as? Int)
      #expect(entry.webValidator == rawEntry["webValidator"] as? String)
      #expect(entry.expectedOutcome == rawEntry["expectedOutcome"] as? String)
      #expect(entry.rejection == rawEntry["rejection"] as? String)
      if let client = rawEntry["client"] as? [String: Int] {
        #expect(entry.client == ContractRequirement(major: client["major"] ?? -1, minMinor: client["minMinor"] ?? -1))
      } else {
        #expect(entry.client == nil)
      }
    }
    // The optional fields are each exercised by at least one entry.
    #expect(entries.contains { $0.client != nil })
    #expect(entries.contains { $0.expectedOutcome != nil })
    #expect(entries.contains { $0.rejection != nil })
    #expect(entries.contains { $0.webValidator != nil })
    #expect(entries.contains { $0.status != nil })
  }

  @Test("The iOS source tree is inside the repository the catalog found")
  func sourceTreeShareRoot() throws {
    let catalog = try FixtureCatalog.locate(environment: [:])
    let ios = try SourceTree.root()
    #expect(ios.standardizedFileURL.resolvingSymlinksInPath().path
      .hasPrefix(catalog.resolvedRoot.deletingLastPathComponent().path))
  }
}
