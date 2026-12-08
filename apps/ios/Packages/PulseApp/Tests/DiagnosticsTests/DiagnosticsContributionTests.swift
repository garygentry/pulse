import SwiftUI
import Testing
import AppShell
@testable import Diagnostics

@MainActor
@Suite("Diagnostics contributions")
struct DiagnosticsContributionTests {
  private func contribution(_ id: String, _ order: Int) -> DiagnosticsContribution {
    DiagnosticsContribution(id: id, order: order) { AnyView(EmptyView()) }
  }

  @Test("DiagnosticsView() has no contributions")
  func defaultHasNoContributions() {
    #expect(DiagnosticsView().contributions.isEmpty)
  }

  @Test("DiagnosticsView orders its contributions")
  func contributionsOrdered() {
    let view = DiagnosticsView(contributions: [contribution("b", 2), contribution("a", 1), contribution("a", 0)])
    #expect(view.contributions.map(\.id) == ["a", "b"])
    #expect(view.contributions.first?.order == 0)
  }
}
