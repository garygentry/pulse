import SwiftUI
import AppShell
import ConnectionStore
import Diagnostics

/// The Settings section root, registered by the app target for `AppSection.settings`: a list of three groups
/// (Servers, Troubleshooting, About). Reads `ConnectionStore` from the environment. The section host supplies the
/// navigation stack, title and chrome.
public struct SettingsRoot: View {
  @Environment(ConnectionStore.self) private var store

  /// Creates the Settings root.
  public init() {}

  public var body: some View {
    SettingsList(model: SettingsModel(store: store))
  }
}

/// Destinations pushed on the Settings navigation stack. Public and `Codable` so a route can land on a Settings
/// sub-screen.
public enum SettingsDestination: String, Hashable, Codable, Sendable {
  /// The Diagnostics screen.
  case diagnostics
}

/// The list itself; owns the model for the screen's lifetime.
private struct SettingsList: View {
  @State private var model: SettingsModel

  init(model: @autoclosure () -> SettingsModel) {
    _model = State(wrappedValue: model())
  }

  var body: some View {
    @Bindable var model = model
    List {
      ServersSection(model: model)
      Section {
        NavigationLink(value: SettingsDestination.diagnostics) {
          Label { Text(SettingsStrings.diagnosticsRow) } icon: { Image(systemName: "stethoscope") }
        }
        .accessibilityIdentifier("settings.diagnostics.row")
      } header: {
        Text(SettingsStrings.diagnosticsHeader)
          .foregroundStyle(Tone.supportingText)
      }
      AboutSection()
    }
    .listStyle(.insetGrouped)
    .accessibilityIdentifier("settings.root")
    .navigationDestination(for: SettingsDestination.self) { destination in
      switch destination {
      case .diagnostics: DiagnosticsView()
      }
    }
    .onChange(of: model.servers.map(\.id)) { model.serversChanged() }
    .sheet(item: $model.renaming) { server in
      RenameSheet(
        server: server,
        onCommit: { text in Task { await model.commitRename(server, to: text) } },
        onCancel: { model.renaming = nil })
    }
    .confirmationDialog(
      Text(SettingsStrings.removeTitle(nickname: model.confirmingRemoval?.nickname ?? "")),
      isPresented: Binding(
        get: { model.confirmingRemoval != nil },
        set: { if !$0 { model.cancelRemove() } }),
      titleVisibility: .visible,
      presenting: model.confirmingRemoval
    ) { server in
      Button(role: .destructive) {
        Task { await model.confirmRemove(server) }
      } label: {
        Text(SettingsStrings.removeConfirm)
      }
      .accessibilityIdentifier("settings.remove.confirm")
      Button(role: .cancel) {
        model.cancelRemove()
      } label: {
        Text(SettingsStrings.renameCancel)
      }
      .accessibilityIdentifier("settings.remove.cancel")
    } message: { server in
      Text(SettingsStrings.removeMessage(nickname: server.nickname, address: server.baseURL.absoluteString))
    }
    .alert(
      Text(model.failure?.title ?? SettingsStrings.errorTitleSwitch),
      isPresented: Binding(
        get: { model.failure != nil },
        set: { if !$0 { model.failure = nil } }),
      presenting: model.failure
    ) { _ in
      Button(role: .cancel) {
        model.failure = nil
      } label: {
        Text(SettingsStrings.errorOK)
      }
      .accessibilityIdentifier("settings.error.ok")
    } message: { _ in
      Text(SettingsStrings.errorMessage)
    }
  }
}
