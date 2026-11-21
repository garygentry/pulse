import SwiftUI
import AppShell
import ConnectionStore

/// A sheet with one text field, prefilled with the current nickname. The prompt shows the host, which is what an
/// empty name commits, so Save is always enabled.
struct RenameSheet: View {
  private let server: SavedServer
  private let onCommit: @MainActor (String) -> Void
  private let onCancel: @MainActor () -> Void
  @State private var text: String
  @FocusState private var focused: Bool
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  init(server: SavedServer, onCommit: @escaping @MainActor (String) -> Void,
       onCancel: @escaping @MainActor () -> Void) {
    self.server = server
    self.onCommit = onCommit
    self.onCancel = onCancel
    _text = State(initialValue: server.nickname)
  }

  private var host: String { server.baseURL.host() ?? server.baseURL.absoluteString }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField(text: $text, prompt: Text(verbatim: host)) {
            Text(SettingsStrings.renameField)
          }
          .focused($focused)
          .textInputAutocapitalization(.words)
          .autocorrectionDisabled()
          .submitLabel(.done)
          .onSubmit { onCommit(text) }
          .accessibilityIdentifier("settings.rename.field")
        } footer: {
          Text(SettingsStrings.renameFooter(host: host))
            .foregroundStyle(Tone.supportingText)
        }
      }
      .navigationTitle(Text(SettingsStrings.renameTitle))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button { onCancel() } label: { Text(SettingsStrings.renameCancel) }
            .accessibilityIdentifier("settings.rename.cancel")
        }
        ToolbarItem(placement: .confirmationAction) {
          Button { onCommit(text) } label: { Text(SettingsStrings.renameSave) }
            .accessibilityIdentifier("settings.rename.save")
        }
      }
    }
    .onAppear { focused = true }
    .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
    .accessibilityIdentifier("settings.rename.sheet")
  }
}
