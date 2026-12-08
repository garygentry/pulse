import Foundation
import NotificationsCore
import Testing
@testable import Notifications

@Suite("Pairing and payload view inputs")
struct PairingViewInputTests {
  static let snapshot = PayloadSnapshot(InterpretedNotification(
    kind: .alert, title: "ExampleHostDown", body: "pulse.example.com is down", severity: .critical,
    status: .firing, destination: .alert(fingerprint: "0000000000000001"), badge: 1,
    deliveredAt: Date(timeIntervalSince1970: 1_800_000_000), collapseId: nil, formatVersion: 1, fallbacks: []))!

  static func result(_ kind: PairingResultKind) -> PairingResult {
    PairingResult(kind: kind, serverName: "Home lab", displayName: "iPhone", releasedServerName: nil,
                  oldServerWarning: nil)
  }

  @Test func sheetIDConstantPerKind() {
    let confirm = PairingConfirmation(kind: .enable(server: "Home lab"), suggestedDisplayName: "iPhone")
    let steps: [PairingSheetStep] = [
      .confirm(confirm), .working(serverName: "Home lab"), .permissionGuidance,
      .result(Self.result(.notReady)),
    ]
    #expect(steps.allSatisfy { NotificationsSheet.pairing($0).id == "pairing" })
    let contents = [
      PayloadSheetContent(snapshot: Self.snapshot, label: .serverUnreachable, serverName: "Home lab",
                          handoffServerName: "Home lab"),
      PayloadSheetContent(snapshot: Self.snapshot, label: .serverNoLongerConnected, serverName: nil,
                          handoffServerName: nil),
    ]
    #expect(contents.allSatisfy { NotificationsSheet.payload($0).id == "payload" })
    #expect(NotificationsSheet.pairing(steps[0]) != NotificationsSheet.pairing(steps[1]))
  }

  @Test func isRedeemedNotRegisteredForNilAndNonOk() {
    #expect(Self.result(.redeem(.redeemed, registration: .ok)).isRedeemed)
    #expect(!Self.result(.redeem(.redeemed, registration: .ok)).isRedeemedNotRegistered)
    let notRegistered: [RegistrationOutcome?] = [nil, .revoked, .capabilityLost, .transient(.apnsUnavailable),
                                                 .transient(.timeout)]
    for registration in notRegistered {
      let result = Self.result(.redeem(.redeemed, registration: registration))
      #expect(result.isRedeemed)
      #expect(result.isRedeemedNotRegistered, "registration \(String(describing: registration))")
    }
    let others: [PairingResultKind] = [
      .redeem(.tokenRefused, registration: nil), .redeem(.timedOut, registration: nil),
      .redeem(.storageFailed, registration: nil), .serverRemoved, .notReady,
    ]
    for kind in others {
      #expect(!Self.result(kind).isRedeemed)
      #expect(!Self.result(kind).isRedeemedNotRegistered)
    }
  }

  @Test func isWorkingOnlyForWorking() {
    let confirm = PairingConfirmation(kind: .move(from: "Home lab", to: "Staging"), suggestedDisplayName: "iPhone")
    #expect(PairingSheetStep.working(serverName: "Home lab").isWorking)
    #expect(!PairingSheetStep.confirm(confirm).isWorking)
    #expect(!PairingSheetStep.permissionGuidance.isWorking)
    #expect(!PairingSheetStep.result(Self.result(.serverRemoved)).isWorking)
  }
}
