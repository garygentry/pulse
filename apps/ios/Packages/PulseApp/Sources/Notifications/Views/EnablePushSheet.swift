import SwiftUI

/// Turn on notifications from a server.
struct EnablePushSheet: View {
  let server: String
  let suggestedDisplayName: String
  let actions: any PairingSheetActions

  var body: some View {
    PairingConfirmationLayout(
      title: NotificationsStrings.pairingEnableTitle(server: server),
      message: NotificationsStrings.pairingEnableMessage,
      confirmLabel: NotificationsStrings.pairingEnableConfirm,
      identifier: "pairing.enable",
      suggestedDisplayName: suggestedDisplayName,
      actions: actions)
  }
}
