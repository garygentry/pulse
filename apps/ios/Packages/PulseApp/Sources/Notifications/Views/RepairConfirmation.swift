import SwiftUI

/// Re-pair this phone with its push server, the recovery path after revocation.
struct RepairConfirmation: View {
  let server: String
  let suggestedDisplayName: String
  let actions: any PairingSheetActions

  var body: some View {
    PairingConfirmationLayout(
      title: NotificationsStrings.pairingRepairTitle(server: server),
      message: NotificationsStrings.pairingRepairMessage(server: server),
      confirmLabel: NotificationsStrings.pairingRepairConfirm,
      identifier: "pairing.repair",
      suggestedDisplayName: suggestedDisplayName,
      actions: actions)
  }
}
