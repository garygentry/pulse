import Foundation
import NotificationsCore
import Testing
@testable import Notifications

@Suite("NotificationsStrings switch helpers")
struct NotificationsStringsTests {
  static let outcomes: [RedeemOutcome] = [
    .redeemed, .tokenRefused, .capReached, .rateLimited, .pushUnavailable, .notSetUp, .unreachable, .timedOut,
    .serverError, .storageFailed,
  ]
  static let registrations: [RegistrationOutcome?] = [nil, .ok, .revoked, .capabilityLost, .transient(.serverError)]

  /// Every result kind: each outcome with every registration variant, plus the two pre-redemption ends.
  static var kinds: [PairingResultKind] {
    outcomes.flatMap { outcome in registrations.map { PairingResultKind.redeem(outcome, registration: $0) } }
      + [.serverRemoved, .notReady]
  }

  static func key(_ resource: LocalizedStringResource) -> String { resource.key }

  @Test func displayNameProblemTotal() {
    let keys = [DisplayNameProblem.empty, .tooLong, .invalidCharacters].map {
      Self.key(NotificationsStrings.displayNameProblem($0))
    }
    #expect(keys == [
      "notifications.pairing.displayName.empty", "notifications.pairing.displayName.tooLong",
      "notifications.pairing.displayName.invalid",
    ])
  }

  @Test func resultCauseTotal() {
    #expect(!Self.kinds.isEmpty)
    for kind in Self.kinds {
      let key = Self.key(NotificationsStrings.resultCause(kind, server: "Home lab"))
      #expect(key.hasPrefix("notifications.result."), "\(kind)")
    }
    let cause = { Self.key(NotificationsStrings.resultCause($0, server: "Home lab")) }
    #expect(cause(.redeem(.redeemed, registration: .ok)) == "notifications.result.success.title %@")
    #expect(cause(.redeem(.redeemed, registration: nil)) == "notifications.result.notRegistered.cause")
    #expect(cause(.redeem(.redeemed, registration: .revoked)) == "notifications.result.notRegistered.cause")
    #expect(cause(.redeem(.timedOut, registration: nil)) == "notifications.result.timedOut.cause %@")
    #expect(cause(.serverRemoved) == "notifications.result.serverRemoved.cause")
    #expect(cause(.notReady) == "notifications.result.notReady.cause")
    // Every non-redeemed outcome has its own cause.
    let distinct = Set(Self.outcomes.filter { $0 != .redeemed }.map { cause(.redeem($0, registration: nil)) })
    #expect(distinct.count == Self.outcomes.count - 1)
  }

  @Test func resultNextStepNilOnlyForRedeemedServerRemovedNotReady() {
    for kind in Self.kinds {
      let next = NotificationsStrings.resultNextStep(kind)
      let expectsNil: Bool
      switch kind {
      case .redeem(.redeemed, _), .serverRemoved, .notReady: expectsNil = true
      case .redeem: expectsNil = false
      }
      #expect((next == nil) == expectsNil, "\(kind)")
    }
    #expect(NotificationsStrings.resultNextStep(.redeem(.timedOut, registration: nil))?.key
      == "notifications.result.unreachable.next")
  }
}
