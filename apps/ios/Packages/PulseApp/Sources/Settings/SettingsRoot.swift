import SwiftUI
import AppShell
import ConnectionStore
import Diagnostics

/// The Settings section root, registered by the app target for `AppSection.settings`. It shows Servers, then feature
/// contributions, then Troubleshooting and About. It reads `ConnectionStore` from the environment; the section host
/// supplies the navigation stack, title and chrome.
public struct SettingsRoot: View {
  @Environment(ConnectionStore.self) private var store
  /// Already ordered. Internal, not private, so tests can read them.
  let contributions: [SettingsContribution]
  let diagnostics: [DiagnosticsContribution]
  let rowAccessory: (@MainActor @Sendable (ServerID) -> AnyView?)?

  /// Creates the Settings root.
  ///
  /// - Parameters:
  ///   - contributions: sections shown between the servers section and the Diagnostics link, in
  ///     `SettingsContribution.ordered(_:)` order. Defaults to none.
  ///   - diagnostics: groups passed to the Diagnostics screen this root pushes. Defaults to none.
  ///   - rowAccessory: an extra view shown under a saved server's row, or `nil` for none. It is called once per row on
  ///     each list evaluation, so it must be cheap and safe to observe. Defaults to `nil`.
  public init(contributions: [SettingsContribution] = [],
              diagnostics: [DiagnosticsContribution] = [],
              rowAccessory: (@MainActor @Sendable (ServerID) -> AnyView?)? = nil) {
    self.contributions = SettingsContribution.ordered(contributions)
    self.diagnostics = diagnostics
    self.rowAccessory = rowAccessory
  }

  public var body: some View {
    SettingsList(model: SettingsModel(store: store), contributions: contributions, diagnostics: diagnostics,
                 rowAccessory: rowAccessory)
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
  let contributions: [SettingsContribution]
  let diagnostics: [DiagnosticsContribution]
  let rowAccessory: (@MainActor @Sendable (ServerID) -> AnyView?)?

  init(model: @autoclosure () -> SettingsModel,
       contributions: [SettingsContribution],
       diagnostics: [DiagnosticsContribution],
       rowAccessory: (@MainActor @Sendable (ServerID) -> AnyView?)?) {
    _model = State(wrappedValue: model())
    self.contributions = contributions
    self.diagnostics = diagnostics
    self.rowAccessory = rowAccessory
  }

  var body: some View {
    @Bindable var model = model
    List {
      ServersSection(model: model, rowAccessory: rowAccessory)
      ForEach(contributions) { contribution in
        contribution.content()
      }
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
      case .diagnostics: DiagnosticsView(contributions: diagnostics)
      }
    }
    .onChange(of: model.servers.map(\.id)) { model.serversChanged() }
    .sheet(item: $model.renaming) { server in
      RenameSheet(
        server: server,
        onCommit: { text in Task { await model.commitRename(server, to: text) } },
        onCancel: { model.renaming = nil })
      .closesForAppRoutes()
    }
    .confirmationDialog(
      Text(SettingsStrings.removeTitle(nickname: model.confirmingRemoval?.nickname ?? "")),
      isPresented: isConfirmingRemoval,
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
      isPresented: isShowingFailure,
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
    .closesForAppRoutes(isPresented: isConfirmingRemoval)
    .closesForAppRoutes(isPresented: isShowingFailure)
  }

  private var isConfirmingRemoval: Binding<Bool> {
    Binding(get: { model.confirmingRemoval != nil }, set: { if !$0 { model.cancelRemove() } })
  }

  private var isShowingFailure: Binding<Bool> {
    Binding(get: { model.failure != nil }, set: { if !$0 { model.failure = nil } })
  }
}
