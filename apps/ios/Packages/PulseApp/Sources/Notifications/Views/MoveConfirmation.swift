import SwiftUI

/// Move notifications from the current push server to another. Declining leaves the current one unchanged.
struct MoveConfirmation: View {
  let from: String
  let to: String
  let suggestedDisplayName: String
  let actions: any PairingSheetActions

  var body: some View {
    PairingConfirmationLayout(
      title: NotificationsStrings.pairingMoveTitle(from: from, to: to),
      message: NotificationsStrings.pairingMoveMessage(from: from, to: to),
      confirmLabel: NotificationsStrings.pairingMoveConfirm,
      identifier: "pairing.move",
      suggestedDisplayName: suggestedDisplayName,
      actions: actions)
  }
}
