import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("EstateSearch")
struct EstateSearchTests {
  /// Typical with host-001 renamed to `web01.example.net`.
  static func webEstate() throws -> WebEstateModel {
    try EstateBuilders.edited { object in
      EstateBuilders.editEstate(&object, "hosts", at: 0) { $0["name"] = "web01.example.net" }
    }.estate
  }

  @Test("Matching ignores case and surrounding whitespace", arguments: ["web", "WEB", "  web ", "\tWeb\n"])
  func caseAndWhitespace(_ query: String) throws {
    let model = try Self.webEstate()
    let result = EstateSearch.filter(model, query: query)
    #expect(result.isFiltered)
    #expect(result.query == "web")
    #expect(result.hosts.map(\.name) == ["web01.example.net"])
  }

  @Test("A service-only match keeps its host, which did not match itself")
  func serviceOnlyMatchKeepsHost() throws {
    let payload = try EstateBuilders.fixture("typical")
    let result = EstateSearch.filter(payload.estate, query: "SVC-003")
    #expect(result.services.map(\.name) == ["svc-003"])
    #expect(result.hosts.map(\.name) == ["host-002.example.net"])
    let rows = InventoryTree.rows(payload, search: "SVC-003")
    #expect(rows.map(\.host.name) == ["host-002.example.net"])
    #expect(rows.first?.matchedSelf == false)
    #expect(rows.first?.services.map(\.service.name) == ["svc-003"])
    let matched = try #require(result.matchedIDs)
    #expect(matched == ["host:host-002.example.net", "svc:host-002.example.net/svc-003"])
  }

  @Test("An empty or whitespace query returns the model's arrays unchanged", arguments: ["", "   ", "\n\t"])
  func emptyQuery(_ query: String) throws {
    let model = try EstateBuilders.fixture("typical").estate
    let result = EstateSearch.filter(model, query: query)
    #expect(!result.isFiltered)
    #expect(result.matchedIDs == nil)
    #expect(result.query == "")
    #expect(result.hosts == model.hosts)
    #expect(result.services == model.services)
    #expect(result.channels == model.channels)
    #expect(result.routingOverrides == model.routingOverrides)
    #expect(result.suppressions == model.suppressions)
  }

  @Test("Channels, routing overrides and suppressions are filtered too")
  func relationshipCollectionsFiltered() throws {
    let model = try EstateBuilders.fixture("typical").estate
    let chat = EstateSearch.filter(model, query: "ops-chat")
    #expect(chat.channels.map(\.name) == ["ops-chat"])
    #expect(chat.routingOverrides.map(\.severity) == ["critical"])
    #expect(chat.suppressions.isEmpty)
    let suppression = EstateSearch.filter(model, query: "host-003.example.net/svc-004")
    #expect(suppression.suppressions.map(\.target) == ["host-003.example.net/svc-004"])
    #expect(suppression.channels.isEmpty)
    #expect(suppression.routingOverrides.isEmpty)
    let none = EstateSearch.filter(model, query: "zzz-no-match")
    #expect(none.isFiltered)
    #expect(none.hosts.isEmpty && none.services.isEmpty && none.channels.isEmpty)
    #expect(none.routingOverrides.isEmpty && none.suppressions.isEmpty)
    #expect(none.matchedIDs == [])
  }

  @Test("Hosts match on collection class and provenance file; order is the model's")
  func classAndProvenance() throws {
    let model = try EstateBuilders.fixture("typical").estate
    #expect(EstateSearch.filter(model, query: "managed-linux").hosts.map(\.name) == ["host-001.example.net"])
    let byFile = EstateSearch.filter(model, query: "hosts.yaml").hosts.map(\.name)
    #expect(byFile == model.hosts.map(\.name))
  }

  @Test("An empty estate gives empty collections")
  func emptyEstate() throws {
    let model = try EstateBuilders.fixture("empty").estate
    let result = EstateSearch.filter(model, query: "web")
    #expect(result.isFiltered)
    #expect(result.hosts.isEmpty && result.services.isEmpty)
  }
}
