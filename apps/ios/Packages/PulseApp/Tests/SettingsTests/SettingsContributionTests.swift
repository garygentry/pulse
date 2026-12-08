import SwiftUI
import Synchronization
import Testing
import AppShell
import ConnectionStore
@testable import Settings

@MainActor
@Suite("Settings contributions", .timeLimit(.minutes(1)))
struct SettingsContributionTests {
  private func settings(_ id: String, _ order: Int) -> SettingsContribution {
    SettingsContribution(id: id, order: order) { AnyView(EmptyView()) }
  }

  private func diagnostics(_ id: String, _ order: Int) -> DiagnosticsContribution {
    DiagnosticsContribution(id: id, order: order) { AnyView(EmptyView()) }
  }

  @Test("SettingsRoot() stores no contributions and no accessory")
  func defaults() {
    let root = SettingsRoot()
    #expect(root.contributions.isEmpty)
    #expect(root.diagnostics.isEmpty)
    #expect(root.rowAccessory == nil)
  }

  @Test("SettingsRoot orders its contributions")
  func rootSortsContributions() {
    let root = SettingsRoot(contributions: [settings("b", 2), settings("a", 1)])
    #expect(root.contributions.map(\.id) == ["a", "b"])
  }

  @Test("Diagnostics contributions are passed through")
  func diagnosticsPassedThrough() {
    let root = SettingsRoot(diagnostics: [diagnostics("d", 1)])
    #expect(root.diagnostics.map(\.id) == ["d"])
  }

  @Test("ServersSection stores the row accessory and forwards the server id")
  func accessoryForwarded() async throws {
    let store = await SettingsFixtures.store()
    let model = SettingsModel(store: store)
    let recorded = Mutex<[ServerID]>([])
    let section = ServersSection(model: model) { id in
      recorded.withLock { $0.append(id) }
      return AnyView(EmptyView())
    }
    let accessory = try #require(section.rowAccessory)
    let server = SettingsFixtures.server(store, "Home")
    #expect(accessory(server.id) != nil)
    #expect(recorded.withLock { $0 } == [server.id])
    #expect(ServersSection(model: model).rowAccessory == nil)
  }
}
