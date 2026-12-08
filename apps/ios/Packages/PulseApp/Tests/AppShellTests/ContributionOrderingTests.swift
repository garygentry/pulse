import SwiftUI
import Testing
@testable import AppShell

/// Each case runs against both contribution types, which share the ordering rule.
@MainActor
@Suite("Contribution ordering")
struct ContributionOrderingTests {
  /// Builds a contribution of either type; `tag` is rendered into the content so tests can tell duplicates apart.
  enum Kind: CaseIterable, Sendable { case settings, diagnostics }

  /// (id, tag) pairs after ordering `items` (id, order, tag) as `kind`.
  private func ordered(_ kind: Kind, _ items: [(id: String, order: Int, tag: Int)]) -> [(id: String, tag: Int)] {
    switch kind {
    case .settings:
      let input = items.map { item in
        (SettingsContribution(id: item.id, order: item.order) { AnyView(EmptyView()) }, item.tag)
      }
      return SettingsContribution.ordered(input.map(\.0)).map { out in
        let index = input.firstIndex { $0.0.id == out.id && $0.0.order == out.order }!
        return (out.id, input[index].1)
      }
    case .diagnostics:
      let input = items.map { item in
        (DiagnosticsContribution(id: item.id, order: item.order) { AnyView(EmptyView()) }, item.tag)
      }
      return DiagnosticsContribution.ordered(input.map(\.0)).map { out in
        let index = input.firstIndex { $0.0.id == out.id && $0.0.order == out.order }!
        return (out.id, input[index].1)
      }
    }
  }

  @Test("Sorted by order, ties keep input order", arguments: Kind.allCases)
  func orderedByOrderThenInput(_ kind: Kind) {
    let result = ordered(kind, [("b", 2, 0), ("a", 1, 0), ("c", 1, 0)])
    #expect(result.map(\.id) == ["a", "c", "b"])
  }

  @Test("A duplicate id keeps the first in sorted order", arguments: Kind.allCases)
  func duplicateIdFirstWins(_ kind: Kind) {
    let result = ordered(kind, [("x", 5, 1), ("x", 1, 2)])
    #expect(result.count == 1)
    #expect(result.first?.id == "x")
    #expect(result.first?.tag == 2)
  }

  @Test("Empty input gives empty output", arguments: Kind.allCases)
  func emptyIsEmpty(_ kind: Kind) {
    #expect(ordered(kind, []).isEmpty)
  }
}
