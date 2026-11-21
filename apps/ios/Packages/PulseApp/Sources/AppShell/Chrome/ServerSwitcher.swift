import ConnectionStore
import SwiftUI

/// The quick server switcher, presented as a sheet from the chrome. Lists every saved server with `ServerRow`;
/// tapping a row switches to it. Offers "Add server" when `\.addServerAction` is set. No rename or remove (those are
/// in Settings).
public struct ServerSwitcher: View {
  @Environment(ConnectionStore.self) private var store
  @Environment(Router.self) private var router
  @Environment(\.addServerAction) private var addServerAction
  @Environment(\.dismiss) private var dismiss
  @State private var switchingID: ServerID?
  @State private var switchFailed = false
  @State private var addRequested = false

  public init() {}

  public var body: some View {
    NavigationStack {
      List {
        Section {
          ForEach(store.servers) { server in
            Button { select(server) } label: {
              ServerRow(server: server, isActive: server.id == store.active?.id,
                        status: ServerListStatus.presentation(for: server, activeID: store.active?.id,
                                                              activeState: store.state),
                        isBusy: server.id == switchingID)
            }
            .buttonStyle(.plain)
            .disabled(switchingID != nil)
          }
        } footer: {
          if switchFailed {
            Text(ShellStrings.routeSwitchFailed)
              .accessibilityIdentifier("switcher.switchFailed")
          }
        }
        if addServerAction != nil {
          Section {
            Button {
              addRequested = true
              dismiss()
            } label: {
              Label { Text(ShellStrings.switcherAdd) } icon: { Image(systemName: "plus") }
            }
            .disabled(switchingID != nil)
            .accessibilityIdentifier("switcher.add")
          }
        }
      }
      .navigationTitle(Text(ShellStrings.switcherTitle))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button { dismiss() } label: { Text(ShellStrings.switcherDone) }
            .accessibilityIdentifier("switcher.done")
        }
      }
    }
    .onDisappear {
      // A sheet cannot be presented while another is dismissing, so the add flow opens once this one has gone.
      if addRequested {
        addRequested = false
        addServerAction?()
      }
    }
  }

  private func select(_ server: SavedServer) {
    guard switchingID == nil else { return }
    if server.id == store.active?.id {
      dismiss()
      return
    }
    switchFailed = false
    switchingID = server.id
    Task {
      await store.switchTo(server.id)
      switchingID = nil
      if store.active?.id == server.id {
        router.showSwitchBanner(nickname: server.nickname)
        dismiss()
      } else {
        switchFailed = true
      }
    }
  }
}
