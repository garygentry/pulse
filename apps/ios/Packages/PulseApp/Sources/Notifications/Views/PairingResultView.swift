import AppShell
import NotificationsCore
import SwiftUI

/// How the pairing flow ended, with its cause and next step. The token is already discarded. Every word comes from
/// `NotificationsStrings`; a server's error message is never shown.
struct PairingResultView: View {
  let result: PairingResult
  /// The coordinator's status, so success reads "Setting up" and then "On for {server}" live.
  let liveStatus: NotificationStatus
  let actions: any PairingSheetActions

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        Text(title)
          .font(.title2.weight(.semibold))
          .accessibilityAddTraits(.isHeader)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("pairing.result.title")
        if result.isRedeemed {
          NotificationStatusLabel(status: liveStatus, serverName: result.serverName)
          if result.isRedeemedNotRegistered {
            StatusLabel(PairingResultPresentation.cause(result))
              .accessibilityIdentifier("pairing.result.cause")
          }
        } else {
          StatusLabel(PairingResultPresentation.cause(result))
            .accessibilityIdentifier("pairing.result.cause")
          if let next = NotificationsStrings.resultNextStep(result.kind) {
            VStack(alignment: .leading, spacing: 4) {
              Text(NotificationsStrings.resultNextStepLabel).font(.subheadline.weight(.semibold))
              Text(next)
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("pairing.result.next")
          }
          if case .redeem(.timedOut, _) = result.kind {
            Text(NotificationsStrings.resultOrphanHint(displayName: result.displayName))
              .fixedSize(horizontal: false, vertical: true)
              .accessibilityIdentifier("pairing.result.orphan")
          }
          if let released = result.releasedServerName {
            Text(NotificationsStrings.resultReleased(server: released))
              .fixedSize(horizontal: false, vertical: true)
              .accessibilityIdentifier("pairing.result.released")
          }
        }
        if let oldServer = result.oldServerWarning {
          // The sheet covers the notice banner, so the old-server warning is repeated here.
          StatusLabel(PairingResultPresentation.oldServerWarning(server: oldServer))
            .accessibilityIdentifier("pairing.result.oldServer")
        }
        Button { actions.finish() } label: { Text(NotificationsStrings.done).frame(maxWidth: .infinity) }
          .prominentActionStyle()
          .accessibilityIdentifier("pairing.result.done")
      }
      .padding()
      // On the content, not the ScrollView: the sheet's own identifier would replace a ScrollView's.
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("pairing.result.\(PairingResultPresentation.key(result.kind))")
    }
  }

  private var title: LocalizedStringResource {
    result.isRedeemed
      ? NotificationsStrings.resultSuccessTitle(server: result.serverName)
      : NotificationsStrings.resultFailureTitle
  }
}

/// Pure presentation of a result: tone, symbol and cause text. Tone rule: `danger` only for `storageFailed` and
/// `serverError`; `ok` only for redeemed with registration `.ok`; every other kind, including
/// redeemed-but-not-registered, is `warn`.
enum PairingResultPresentation {
  static func cause(_ result: PairingResult) -> StatusPresentation {
    let label = NotificationsStrings.resultCause(result.kind, server: result.serverName)
    switch result.kind {
    case .redeem(.redeemed, registration: .ok?):
      return StatusPresentation(tone: .ok, label: label, symbol: "checkmark.circle", variant: .dot)
    case .redeem(.redeemed, _):
      return StatusPresentation(tone: .warn, label: label, symbol: "clock.arrow.circlepath", variant: .dot)
    case .redeem(.serverError, _), .redeem(.storageFailed, _):
      return StatusPresentation(tone: .danger, label: label, symbol: "xmark.circle", variant: .dot)
    case .redeem(.unreachable, _), .redeem(.timedOut, _):
      return StatusPresentation(tone: .warn, label: label, symbol: "wifi.exclamationmark", variant: .dot)
    case .redeem(.tokenRefused, _), .redeem(.capReached, _), .redeem(.rateLimited, _), .redeem(.pushUnavailable, _),
         .redeem(.notSetUp, _), .serverRemoved:
      return StatusPresentation(tone: .warn, label: label, symbol: "exclamationmark.triangle", variant: .dot)
    case .notReady:
      return StatusPresentation(tone: .warn, label: label, symbol: "hourglass", variant: .dot)
    }
  }

  /// The in-sheet old-server row: always `warn`.
  static func oldServerWarning(server: String) -> StatusPresentation {
    StatusPresentation(tone: .warn, label: NotificationsStrings.resultOldServerWarning(server: server),
                       symbol: "exclamationmark.triangle", variant: .dot)
  }

  /// Identifier token per kind (`pairing.result.<key>`).
  static func key(_ kind: PairingResultKind) -> String {
    switch kind {
    case .redeem(.redeemed, registration: .ok?): "redeemed"
    case .redeem(.redeemed, _): "redeemedNotRegistered"
    case .redeem(.tokenRefused, _): "tokenRefused"
    case .redeem(.capReached, _): "capReached"
    case .redeem(.rateLimited, _): "rateLimited"
    case .redeem(.pushUnavailable, _): "pushUnavailable"
    case .redeem(.notSetUp, _): "notSetUp"
    case .redeem(.unreachable, _): "unreachable"
    case .redeem(.timedOut, _): "timedOut"
    case .redeem(.serverError, _): "serverError"
    case .redeem(.storageFailed, _): "storageFailed"
    case .serverRemoved: "serverRemoved"
    case .notReady: "notReady"
    }
  }
}
