import Foundation
import Testing
import AppShell
import ConnectionStore
@testable import Settings

@MainActor
@Suite("Settings model", .timeLimit(.minutes(1)))
struct SettingsModelTests {
  private func other(than active: SavedServer?, in store: ConnectionStore) -> SavedServer {
    store.servers.first { $0.id != active?.id }!
  }

  @Test("Selecting the active server makes no store call")
  func selectActiveIsNoOp() async throws {
    let store = await SettingsFixtures.store()
    let model = SettingsModel(store: store)
    let active = try #require(store.active)
    await model.select(active)
    #expect(store.active?.id == active.id)
    #expect(model.failure == nil)
    #expect(model.pending.isEmpty)
  }

  @Test("Selecting another server switches to it and clears pending")
  func selectSwitches() async throws {
    let store = await SettingsFixtures.store()
    let model = SettingsModel(store: store)
    let target = other(than: store.active, in: store)
    await model.select(target)
    #expect(store.active?.id == target.id)
    #expect(model.isActive(target))
    #expect(model.failure == nil)
    #expect(model.pending.isEmpty)
  }

  @Test("A switch to a server removed meanwhile reports the switch failure")
  func selectUnknownFails() async {
    let store = await SettingsFixtures.store()
    let model = SettingsModel(store: store)
    let gone = SettingsFixtures.stranger()
    await model.select(gone)
    #expect(store.lastStoreError == .unknownServer(gone.id))
    #expect(model.failure == .switchServer(gone.id))
    #expect(model.pending.isEmpty)
  }

  @Test("Rename commits the trimmed name")
  func renameCommits() async {
    let store = await SettingsFixtures.store()
    let model = SettingsModel(store: store)
    let lab = SettingsFixtures.server(store, "Lab")
    model.beginRename(lab)
    #expect(model.renaming == lab)
    await model.commitRename(lab, to: "  Rack 2 ")
    #expect(model.renaming == nil)
    #expect(store.server(lab.id)?.nickname == "Rack 2")
    #expect(model.failure == nil)
    #expect(model.pending.isEmpty)
  }

  @Test("Rename to an empty name commits the host")
  func renameEmptyUsesHost() async {
    let store = await SettingsFixtures.store()
    let model = SettingsModel(store: store)
    let lab = SettingsFixtures.server(store, "Lab")
    await model.commitRename(lab, to: "   ")
    #expect(store.server(lab.id)?.nickname == "127.0.0.1")
  }

  @Test("Renaming a server removed meanwhile reports the rename failure")
  func renameUnknownFails() async {
    let store = await SettingsFixtures.store()
    let model = SettingsModel(store: store)
    let gone = SettingsFixtures.stranger()
    await model.commitRename(gone, to: "Elsewhere")
    #expect(model.failure == .rename(gone.id))
    #expect(model.pending.isEmpty)
  }

  @Test("Remove asks for confirmation and removes nothing until it is confirmed")
  func removeOnlyAfterConfirmation() async {
    let store = await SettingsFixtures.store()
    let model = SettingsModel(store: store)
    let lab = SettingsFixtures.server(store, "Lab")

    model.requestRemove(lab)
    #expect(model.confirmingRemoval == lab)
    #expect(store.server(lab.id) != nil)
    #expect(store.servers.count == 2)

    model.cancelRemove()
    #expect(model.confirmingRemoval == nil)
    #expect(store.server(lab.id) != nil)
    #expect(store.servers.count == 2)

    model.requestRemove(lab)
    await model.confirmRemove(lab)
    #expect(model.confirmingRemoval == nil)
    #expect(store.server(lab.id) == nil)
    #expect(store.servers.count == 1)
    #expect(model.failure == nil)
    #expect(model.pending.isEmpty)
  }

  @Test("Removing the active server activates the remaining one")
  func removeActive() async throws {
    let store = await SettingsFixtures.store()
    let model = SettingsModel(store: store)
    let active = try #require(store.active)
    model.requestRemove(active)
    await model.confirmRemove(active)
    #expect(store.servers.count == 1)
    #expect(store.active != nil)
    #expect(store.active?.id != active.id)
  }

  @Test("Removing a server that is already gone reports nothing")
  func removeUnknownIsSilent() async {
    let store = await SettingsFixtures.store()
    let model = SettingsModel(store: store)
    let gone = SettingsFixtures.stranger()
    model.requestRemove(gone)
    await model.confirmRemove(gone)
    #expect(store.lastStoreError == .unknownServer(gone.id))
    #expect(model.failure == nil)
    #expect(model.pending.isEmpty)
    #expect(store.servers.count == 2)
  }

  @Test("A server that disappears closes its open rename sheet and removal dialog")
  func disappearanceClosesSheets() async {
    let store = await SettingsFixtures.store()
    let model = SettingsModel(store: store)
    let lab = SettingsFixtures.server(store, "Lab")
    model.beginRename(lab)
    model.confirmingRemoval = lab
    await store.remove(lab.id)
    model.serversChanged()
    #expect(model.renaming == nil)
    #expect(model.confirmingRemoval == nil)
  }

  @Test("Add server invokes the app's add action and nothing else")
  func addActionInvoked() async {
    let store = await SettingsFixtures.store()
    let model = SettingsModel(store: store)
    let counter = Counter()
    model.addServer(using: AddServerAction { counter.value += 1 })
    #expect(counter.value == 1)
    #expect(store.servers.count == 2)
    model.addServer(using: nil)
    #expect(counter.value == 1)
  }

  @Test("Non-active rows show their last handshake, the active row its live state")
  func rowStatus() async throws {
    let store = await SettingsFixtures.store()
    let model = SettingsModel(store: store)
    let active = try #require(store.active)
    let idle = other(than: active, in: store)
    #expect(model.status(for: idle) == HandshakeRecord.neverCheckedPresentation)
    #expect(model.status(for: active) == ServerListStatus.presentation(
      for: active, activeID: active.id, activeState: store.state))
  }

  @Test("Every failure has its own title")
  func failureTitles() {
    let id = ServerID.make()
    let keys = [SettingsFailure.rename(id), .remove(id), .switchServer(id)].map { $0.title.key }
    #expect(keys == ["settings.error.title.rename", "settings.error.title.remove", "settings.error.title.switch"])
  }

  @Test("Many servers stay listed in order and each can be selected")
  func manyServers() async {
    let seeds = (0..<20).map { (baseURL: URL(string: "https://127.0.0.1:\(1000 + $0)")!, nickname: Optional("S\($0)")) }
    let store = await SettingsFixtures.store(seeds)
    let model = SettingsModel(store: store)
    #expect(model.servers.count == 20)
    let last = model.servers.last!
    await model.select(last)
    #expect(store.active?.id == last.id)
  }
}

@MainActor
private final class Counter {
  var value = 0
}
