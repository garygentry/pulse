import AppShell
import Foundation
import NotificationsCore
import PulseTestSupport
import Testing
@testable import Notifications

/// Every result kind the pairing sheet can show.
enum PairingResultFixtures {
  static let failedOutcomes: [RedeemOutcome] = [
    .tokenRefused, .capReached, .rateLimited, .pushUnavailable, .notSetUp, .unreachable, .timedOut, .serverError,
    .storageFailed,
  ]
  static let registrations: [RegistrationOutcome?] = [nil, .ok, .revoked, .capabilityLost, .transient(.timeout)]

  static let allKinds: [PairingResultKind] =
    failedOutcomes.map { .redeem($0, registration: nil) }
    + registrations.map { .redeem(.redeemed, registration: $0) }
    + [.serverRemoved, .notReady]

  /// Exhaustive by construction: a new outcome breaks compilation here.
  static func outcomeName(_ outcome: RedeemOutcome) -> String {
    switch outcome {
    case .redeemed: "redeemed"
    case .tokenRefused: "tokenRefused"
    case .capReached: "capReached"
    case .rateLimited: "rateLimited"
    case .pushUnavailable: "pushUnavailable"
    case .notSetUp: "notSetUp"
    case .unreachable: "unreachable"
    case .timedOut: "timedOut"
    case .serverError: "serverError"
    case .storageFailed: "storageFailed"
    }
  }

  static func result(_ kind: PairingResultKind) -> PairingResult {
    PairingResult(kind: kind, serverName: "Home lab", displayName: "iPhone", releasedServerName: nil,
                  oldServerWarning: nil)
  }
}

@MainActor
@Suite struct PairingResultPresentationTests {
  typealias F = PairingResultFixtures

  @Test func coversEveryKind() {
    #expect(F.allKinds.count == 9 + 5 + 2)
    var outcomes = Set<String>()
    for kind in F.allKinds {
      if case .redeem(let outcome, _) = kind { outcomes.insert(F.outcomeName(outcome)) }
      let presentation = PairingResultPresentation.cause(F.result(kind))
      #expect(presentation.variant == .dot)
      #expect(!PairingResultPresentation.key(kind).isEmpty)
    }
    #expect(outcomes.count == 10)
  }

  @Test func keysUnique() {
    let keys = F.allKinds.map(PairingResultPresentation.key)
    // The four redeemed-but-not-ok variants share `redeemedNotRegistered`.
    #expect(Set(keys).count == 9 + 2 + 2)
    #expect(Set(keys) == [
      "redeemed", "redeemedNotRegistered", "tokenRefused", "capReached", "rateLimited", "pushUnavailable",
      "notSetUp", "unreachable", "timedOut", "serverError", "storageFailed", "serverRemoved", "notReady",
    ])
  }

  @Test func okOnlyForRedeemedOk() {
    for kind in F.allKinds {
      let tone = PairingResultPresentation.cause(F.result(kind)).tone
      #expect((tone == .ok) == (kind == .redeem(.redeemed, registration: .ok)))
    }
  }

  @Test func dangerOnlyForServerErrorAndStorageFailed() {
    for kind in F.allKinds {
      let tone = PairingResultPresentation.cause(F.result(kind)).tone
      let expected = kind == .redeem(.serverError, registration: nil) || kind == .redeem(.storageFailed, registration: nil)
      #expect((tone == .danger) == expected)
    }
  }

  @Test func everythingElseWarn() {
    for kind in F.allKinds {
      let tone = PairingResultPresentation.cause(F.result(kind)).tone
      switch kind {
      case .redeem(.redeemed, registration: .ok?), .redeem(.serverError, _), .redeem(.storageFailed, _):
        #expect(tone != .warn)
      default:
        #expect(tone == .warn)
      }
    }
  }

  @Test func oldServerWarningIsWarn() {
    let presentation = PairingResultPresentation.oldServerWarning(server: "pulse-a")
    #expect(presentation.tone == .warn)
    #expect(presentation.variant == .dot)
    #expect(presentation.label.key == NotificationsStrings.resultOldServerWarning(server: "pulse-a").key)
  }

  @Test func everySymbolNonEmpty() {
    for kind in F.allKinds {
      #expect(!PairingResultPresentation.cause(F.result(kind)).symbol.isEmpty)
    }
    #expect(!PairingResultPresentation.oldServerWarning(server: "pulse-a").symbol.isEmpty)
  }

  @Test func causeLabelMatchesStrings() {
    for kind in F.allKinds {
      #expect(PairingResultPresentation.cause(F.result(kind)).label.key
        == NotificationsStrings.resultCause(kind, server: "Home lab").key)
    }
  }
}

/// Confirm with an invalid name sends nothing; a valid one confirms the name as typed.
@MainActor
@Suite struct PairingConfirmSubmitTests {
  final class RecordingActions: PairingSheetActions {
    var confirmed: [String] = []
    var declines = 0
    var finishes = 0
    func confirm(displayName: String) { confirmed.append(displayName) }
    func decline() { declines += 1 }
    func finish() { finishes += 1 }
  }

  @Test(arguments: ["", "   ", "!", String(repeating: "a", count: 65)])
  func invalidNameCallsNothing(name: String) {
    let actions = RecordingActions()
    #expect(PairingConfirmationLayout.submit(name: name, actions: actions) != nil)
    #expect(actions.confirmed.isEmpty)
    #expect(actions.declines == 0)
    #expect(actions.finishes == 0)
  }

  @Test func validNameConfirms() {
    let actions = RecordingActions()
    #expect(PairingConfirmationLayout.submit(name: "Lab phone", actions: actions) == nil)
    #expect(actions.confirmed == ["Lab phone"])
    #expect(actions.declines == 0)
  }

  @Test func noPairingViewDisables() throws {
    let files = ["PairingSheet.swift", "EnablePushSheet.swift", "MoveConfirmation.swift", "RepairConfirmation.swift",
                 "PermissionGuidance.swift", "PairingResultView.swift"]
    for file in files {
      let text = try SourceTree.read("Packages/PulseApp/Sources/Notifications/Views/\(file)")
      #expect(!text.contains(".disabled("), "\(file)")
    }
  }
}
