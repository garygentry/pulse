import Foundation
import Testing
@testable import MonitoringCore

@Suite("FacetSelection")
struct FacetSelectionTests {
  @Test("activeCount sums the selected values over facets")
  func activeCount() {
    let selection = FacetSelection(values: [.severity: ["critical", "warning"], .ack: ["acked"], .group: []])
    #expect(selection.activeCount == 3)
    #expect(!selection.isEmpty)
    #expect(FacetSelection.none.activeCount == 0)
    #expect(FacetSelection.none.isEmpty)
  }

  @Test("toggle inserts then removes")
  func toggle() {
    var selection = FacetSelection.none
    selection.toggle("critical", in: .severity)
    #expect(selection.values[.severity] == ["critical"])
    #expect(selection.activeCount == 1)
    selection.toggle("warning", in: .severity)
    #expect(selection.values[.severity] == ["critical", "warning"])
    selection.toggle("critical", in: .severity)
    #expect(selection.values[.severity] == ["warning"])
    selection.toggle("warning", in: .severity)
    #expect(selection.isEmpty)
    #expect(selection == .none)
  }

  @Test("Facet.queryKey and order")
  func queryKeys() {
    #expect(Facet.allCases.map(\.queryKey) == ["sev", "state", "group", "hs", "family", "ack"])
    #expect(Facet.allCases.map(\.rawValue) == ["severity", "state", "group", "hostService", "ruleFamily", "ack"])
  }
}
