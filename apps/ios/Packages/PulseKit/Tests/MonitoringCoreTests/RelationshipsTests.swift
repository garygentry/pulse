import Foundation
import PulseKit
import PulseTestSupport
import Testing
@testable import MonitoringCore

@Suite("Relationships")
struct RelationshipsTests {
  @Test("Rows come from the unfiltered model even while a search is active")
  func unfilteredModel() throws {
    let model = try EstateBuilders.fixture("typical").estate
    let filtered = EstateSearch.filter(model, query: "zzz-no-match")
    #expect(filtered.channels.isEmpty)
    let rows = Relationships.rows(model)
    #expect(rows.channels.map(\.id) == ["channel:0"])
    #expect(rows.channels.map(\.name) == model.channels.map(\.name))
    #expect(rows.routingOverrides.map(\.id) == ["routing:0"])
    #expect(rows.routingOverrides.first?.severity == "critical")
    #expect(rows.routingOverrides.first?.channels == ["ops-chat"])
    #expect(rows.suppressions.map(\.id) == ["suppression:0"])
    #expect(rows.suppressions.first?.target == "host-003.example.net/svc-004")
    #expect(rows.suppressions.first?.rationale == model.suppressions.first?.rationale)
  }

  @Test("Channel rows expose only the credential display text")
  func credentialDisplayOnly() throws {
    let model = try EstateBuilders.fixture("typical").estate
    let rows = Relationships.rows(model)
    let channel = try #require(rows.channels.first)
    let source = try #require(model.channels.first)
    #expect(channel.credentialDisplay == source.credential.display)
    #expect(CredentialText.display(source.credential) == source.credential.display)
    #expect(CredentialText.display(nil) == nil)
    // The row type has no field holding the credential reference or the channel options.
    let labels = Mirror(reflecting: channel).children.compactMap(\.label)
    #expect(labels == ["id", "name", "kind", "credentialDisplay", "provenance"])
  }

  @Test("Unknown channel kind and suppression class keep their raw values")
  func unknownEnumsRaw() throws {
    let payload = try EstateBuilders.edited { object in
      EstateBuilders.editEstate(&object, "channels", at: 0) { $0["kind"] = "carrier-pigeon" }
      EstateBuilders.editEstate(&object, "suppressions", at: 0) { $0["class"] = "future-class" }
    }
    let rows = Relationships.rows(payload.estate)
    #expect(rows.channels.first?.kind == .unknown("carrier-pigeon"))
    #expect(rows.suppressions.first?.suppressionClass == .unknown("future-class"))
  }

  @Test("An empty estate gives empty relationship rows")
  func emptyEstate() throws {
    let rows = Relationships.rows(try EstateBuilders.fixture("empty").estate)
    #expect(rows.channels.isEmpty && rows.routingOverrides.isEmpty && rows.suppressions.isEmpty)
  }

  @Test("Hidden only while a search is active and the tree is empty")
  func isHidden() {
    #expect(Relationships.isHidden(search: "web", treeIsEmpty: true))
    #expect(!Relationships.isHidden(search: "web", treeIsEmpty: false))
    #expect(!Relationships.isHidden(search: "", treeIsEmpty: true))
    #expect(!Relationships.isHidden(search: "   ", treeIsEmpty: true))
    #expect(!Relationships.isHidden(search: "", treeIsEmpty: false))
  }

  // MARK: CredentialRef source scan

  static let sources = "Packages/PulseKit/Sources/MonitoringCore"
  static let allowedFile = "CredentialText.swift"

  /// "path:line" for every stored `CredentialRef` field (a `let`/`var` typed `CredentialRef` or `CredentialRef?`,
  /// or an enum case payload of that type) on a non-comment line.
  static func credentialFields(in text: String, path: String) -> [String] {
    let field = /\b(let|var)\s+`?\w+`?\s*:\s*CredentialRef\b/
    let payload = /\bcase\s+\w+\s*\([^)]*\bCredentialRef\b/
    var found: [String] = []
    for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
      let code = line.split(separator: "//", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
      if code.contains(field) || code.contains(payload) { found.append("\(path):\(index + 1)") }
    }
    return found
  }

  @Test("No MonitoringCore type stores a CredentialRef outside CredentialText")
  func noStoredCredentialRef() throws {
    let files = try SourceTree.swiftFiles(under: Self.sources)
    #expect(!files.isEmpty, "no Swift files under \(Self.sources)")
    for file in files where !file.path.hasSuffix("/" + Self.allowedFile) {
      for violation in Self.credentialFields(in: file.text, path: file.path) {
        Issue.record(Comment(rawValue: "\(violation): stores a CredentialRef"))
      }
    }
  }

  @Test("The CredentialRef scan flags stored fields and ignores parameters and comments")
  func scanFlagsPlantedFields() {
    let planted = """
      struct Leak {
        let credential: CredentialRef
        public var other: CredentialRef?
      }
      enum Holder { case value(String, CredentialRef) }
      // let commented: CredentialRef
      func show(_ ref: CredentialRef?) -> String? { ref?.display }
      """
    #expect(Self.credentialFields(in: planted, path: "x") == ["x:2", "x:3", "x:5"])
  }
}
