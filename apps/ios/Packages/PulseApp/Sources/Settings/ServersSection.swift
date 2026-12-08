import SwiftUI
import AppShell
import ConnectionStore

/// The Servers group's interaction state, one instance per `SettingsRoot`. Mutations go to `ConnectionStore`, which
/// serialises them; this model only tracks what the UI shows while one is pending, and which failure to report.
@MainActor @Observable
final class SettingsModel {
  /// The server whose rename sheet is open, or `nil`.
  var renaming: SavedServer?
  /// The server awaiting remove confirmation, or `nil`. Drives the confirmation dialog.
  var confirmingRemoval: SavedServer?
  /// Servers with a mutation in flight. Their rows show progress and ignore input.
  private(set) var pending: Set<ServerID> = []
  /// Set when `ConnectionStore.lastStoreError` is non-`nil` right after a mutation this model awaited.
  var failure: SettingsFailure?

  @ObservationIgnored let store: ConnectionStore

  init(store: ConnectionStore) {
    self.store = store
  }

  /// Every saved server, in the store's order.
  var servers: [SavedServer] { store.servers }

  /// Whether `server` is the active one.
  func isActive(_ server: SavedServer) -> Bool { server.id == store.active?.id }

  /// The status the row for `server` shows: live state for the active server, its last handshake otherwise.
  func status(for server: SavedServer) -> StatusPresentation {
    ServerListStatus.presentation(for: server, activeID: store.active?.id, activeState: store.state)
  }

  /// Whether a change to `server` is in flight (this model's, or a removal the store is running).
  func isBusy(_ server: SavedServer) -> Bool {
    pending.contains(server.id) || store.pendingRemovals.contains(server.id)
  }

  /// Tap on a row. No-op for the active server or a pending row.
  func select(_ server: SavedServer) async {
    guard server.id != store.active?.id, !pending.contains(server.id) else { return }
    pending.insert(server.id)
    defer { pending.remove(server.id) }
    await store.switchTo(server.id)
    if store.lastStoreError != nil { failure = .switchServer(server.id) }
  }

  /// Opens the rename sheet for `server`.
  func beginRename(_ server: SavedServer) {
    guard !pending.contains(server.id) else { return }
    renaming = server
  }

  /// Commits the rename sheet. Trims; an empty result becomes the host. An unchanged name calls nothing.
  func commitRename(_ server: SavedServer, to proposed: String) async {
    renaming = nil
    let name = Self.effectiveNickname(proposed, for: server)
    guard name != server.nickname, !pending.contains(server.id) else { return }
    pending.insert(server.id)
    defer { pending.remove(server.id) }
    await store.rename(server.id, to: name)
    if store.lastStoreError != nil { failure = .rename(server.id) }
  }

  /// Asks for confirmation before removing `server`. Removes nothing by itself.
  func requestRemove(_ server: SavedServer) {
    guard !pending.contains(server.id) else { return }
    confirmingRemoval = server
  }

  /// The confirmation dialog was cancelled or dismissed; nothing changes.
  func cancelRemove() {
    confirmingRemoval = nil
  }

  /// Called only from the confirmation dialog's destructive button.
  func confirmRemove(_ server: SavedServer) async {
    confirmingRemoval = nil
    guard !pending.contains(server.id) else { return }
    pending.insert(server.id)
    defer { pending.remove(server.id) }
    await store.remove(server.id)
    switch store.lastStoreError {
    case nil, .unknownServer?: break                  // already gone: nothing to report
    case _?: failure = .remove(server.id)
    }
  }

  /// Closes the rename sheet if its server disappeared from the list.
  func serversChanged() {
    let ids = Set(store.servers.map(\.id))
    if let renaming, !ids.contains(renaming.id) { self.renaming = nil }
    if let confirmingRemoval, !ids.contains(confirmingRemoval.id) { self.confirmingRemoval = nil }
  }

  /// Runs the app's add-server action. Settings never presents the flow itself.
  func addServer(using action: AddServerAction?) {
    action?()
  }

  /// The name a rename commits for `proposed`: trimmed, or the host when empty.
  static func effectiveNickname(_ proposed: String, for server: SavedServer) -> String {
    let trimmed = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? (server.baseURL.host() ?? server.baseURL.absoluteString) : trimmed
  }
}

/// Which operation failed. All three show the same generic message; the case selects the title only.
enum SettingsFailure: Identifiable, Hashable {
  case rename(ServerID), remove(ServerID), switchServer(ServerID)
  var id: Self { self }

  var title: LocalizedStringResource {
    switch self {
    case .rename: SettingsStrings.errorTitleRename
    case .remove: SettingsStrings.errorTitleRemove
    case .switchServer: SettingsStrings.errorTitleSwitch
    }
  }
}

/// The Servers group. One `ServerRow` per saved server, then an "Add server" row that runs `\.addServerAction`
/// (hidden when it is `nil`). A server whose `rowAccessory` result is non-nil shows that view below its row.
struct ServersSection: View {
  let model: SettingsModel
  /// An extra view under a server's row. A `nil` closure or a `nil` result shows nothing.
  let rowAccessory: (@MainActor @Sendable (ServerID) -> AnyView?)?
  @Environment(\.addServerAction) private var addServerAction

  init(model: SettingsModel, rowAccessory: (@MainActor @Sendable (ServerID) -> AnyView?)? = nil) {
    self.model = model
    self.rowAccessory = rowAccessory
  }

  var body: some View {
    Section {
      ForEach(model.servers, id: \.id) { server in
        if let accessory = rowAccessory?(server.id) {
          // A sibling of the row's Button, outside its label: it keeps its own accessibility element and identifier,
          // and tapping it never selects the server.
          VStack(alignment: .leading, spacing: 6) {
            row(server)
            accessory
              .accessibilityIdentifier("settings.server.accessory.\(server.id)")
          }
        } else {
          row(server)
        }
      }
      if let addServerAction {
        Button {
          model.addServer(using: addServerAction)
        } label: {
          Label { Text(SettingsStrings.serversAdd) } icon: { Image(systemName: "plus") }
        }
        .accessibilityIdentifier("settings.servers.add")
      }
    } header: {
      Text(SettingsStrings.serversHeader)
        .foregroundStyle(Tone.supportingText)
    }
  }

  private func row(_ server: SavedServer) -> some View {
    let active = model.isActive(server)
    let busy = model.isBusy(server)
    return Button {
      Task { await model.select(server) }
    } label: {
      ServerRow(server: server, isActive: active, status: model.status(for: server), isBusy: busy)
    }
    .buttonStyle(.plain)
    .disabled(busy)
    .accessibilityHint(active ? Text(verbatim: "") : Text(SettingsStrings.serverHint))
    .accessibilityValue(busy ? Text(SettingsStrings.serverPending) : Text(verbatim: ""))
    .contextMenu {
      Button {
        model.beginRename(server)
      } label: {
        Label { Text(SettingsStrings.serverRename) } icon: { Image(systemName: "pencil") }
      }
      Button(role: .destructive) {
        model.requestRemove(server)
      } label: {
        Label { Text(SettingsStrings.serverRemove) } icon: { Image(systemName: "trash") }
      }
    }
    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
      // No destructive role: SwiftUI animates a destructive swipe action's row out at once, before the
      // confirmation. The list then disagrees with the data, and the later removal (or a Cancel) crashes it.
      Button {
        model.requestRemove(server)
      } label: {
        Label { Text(SettingsStrings.serverRemove) } icon: { Image(systemName: "trash") }
      }
      .tint(Tone.danger.foreground)
      .accessibilityIdentifier("settings.server.remove.\(server.id)")
    }
    .accessibilityAction(named: Text(SettingsStrings.serverRename)) { model.beginRename(server) }
    .accessibilityAction(named: Text(SettingsStrings.serverRemove)) { model.requestRemove(server) }
  }
}
