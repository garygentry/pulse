import NotificationsCore
import PulseKit
import SwiftUI

/// The one sheet this feature presents. The identity is constant per kind, so a step change or a replaced payload
/// updates the open sheet in place instead of dismissing and re-presenting it.
enum NotificationsSheet: Identifiable, Equatable {
  case pairing(PairingSheetStep)
  case payload(PayloadSheetContent)

  var id: String {
    switch self {
    case .pairing: "pairing"
    case .payload: "payload"
    }
  }
}

/// What the pairing flow shows. Each step replaces the previous one in the same sheet.
enum PairingSheetStep: Equatable {
  /// Enable, move or re-pair confirmation with the display-name field.
  case confirm(PairingConfirmation)
  /// Permission prompt and redemption in progress. Not dismissible.
  case working(serverName: String)
  /// Permission denied or previously denied. The token is already discarded.
  case permissionGuidance
  /// How the flow ended: a redemption outcome, success, or an end before redemption (`serverRemoved`, `notReady`).
  case result(PairingResult)
}

extension PairingSheetStep {
  /// The working step cannot be swiped away: the outcome must be shown.
  var isWorking: Bool { if case .working = self { true } else { false } }
}

struct PairingConfirmation: Equatable {
  enum Kind: Equatable {
    /// No push server yet (`PairingMode.fresh`).
    case enable(server: String)
    /// `PairingMode.move(from:)`: from the current push server to the link's server.
    case move(from: String, to: String)
    /// `PairingMode.repair`.
    case repair(server: String)
  }
  let kind: Kind
  /// `DisplayName.sanitise(deviceModel:)` of the device model.
  let suggestedDisplayName: String
}

/// How the pairing flow ended.
enum PairingResultKind: Equatable {
  /// One redemption attempt finished; `registration` is the first PUT's outcome when redemption succeeded.
  case redeem(RedeemOutcome, registration: RegistrationOutcome?)
  /// The server was removed while the flow ran.
  case serverRemoved
  /// The app was not ready in time; nothing was sent.
  case notReady
}

struct PairingResult: Equatable {
  let kind: PairingResultKind
  /// The link's server nickname.
  let serverName: String
  /// The display name that was sent, for the timed-out orphan hint.
  let displayName: String
  /// For a failed move or re-pair: the server released before redemption failed.
  let releasedServerName: String?
  /// The old server's nickname when unregistering from it failed; shown inside the result sheet, because the sheet
  /// covers the notice banner.
  let oldServerWarning: String?
}

extension PairingResult {
  /// Redeemed, whatever the first registration did.
  var isRedeemed: Bool { if case .redeem(.redeemed, _) = kind { true } else { false } }
  /// Redeemed, but the first PUT did not return `.ok` (including no registration outcome at all).
  var isRedeemedNotRegistered: Bool {
    if case .redeem(.redeemed, let registration) = kind { registration != .ok } else { false }
  }
}

/// The flow's operator actions. The pairing flow conforms. Each call is idempotent for the current step.
@MainActor
protocol PairingSheetActions: AnyObject {
  /// Confirm with the display name as typed. The flow trims and validates again before redeeming, so a race cannot
  /// send an invalid name.
  func confirm(displayName: String)
  /// Decline: the token is discarded and nothing changes.
  func decline()
  /// Close the guidance or result step.
  func finish()
}
