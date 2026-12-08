import Foundation
import NotificationsCore
import Testing

@Suite struct PermissionSnapshotTests {
  typealias Setting = PermissionSnapshot.Setting
  typealias Authorization = PermissionSnapshot.Authorization

  static let authorizations: [Authorization] = [.notDetermined, .denied, .authorized, .provisional, .ephemeral]
  static let settings: [Setting] = [.enabled, .disabled, .notSupported]

  @Test("Every authorisation × presentation setting × Time Sensitive", arguments: authorizations)
  func everyCombination(authorization: Authorization) {
    var checked = 0
    for lockScreen in Self.settings {
      for notificationCenter in Self.settings {
        for alertStyle in Self.settings {
          for timeSensitive in Self.settings {
            let snapshot = PermissionSnapshot(
              authorization: authorization, lockScreen: lockScreen, notificationCenter: notificationCenter,
              alertStyle: alertStyle, timeSensitive: timeSensitive)
            let notAuthorised = authorization == .denied || authorization == .notDetermined
            let allDisabled = [lockScreen, notificationCenter, alertStyle].allSatisfy { $0 == .disabled }
            let expectedOff = notAuthorised || allDisabled
            #expect(snapshot.isOff == expectedOff, "\(snapshot)")
            #expect(snapshot.timeSensitiveOff == (!expectedOff && timeSensitive == .disabled), "\(snapshot)")
            checked += 1
          }
        }
      }
    }
    #expect(checked == 81)
  }

  @Test("notSupported never counts as disabled")
  func notSupportedIsNotDisabled() {
    let snapshot = PermissionSnapshot(
      authorization: .authorized, lockScreen: .notSupported, notificationCenter: .disabled, alertStyle: .disabled,
      timeSensitive: .notSupported)
    #expect(!snapshot.isOff)
    #expect(!snapshot.timeSensitiveOff)
  }

  @Test("Denied with Time Sensitive disabled: the stronger message wins")
  func deniedHidesTimeSensitiveNote() {
    let snapshot = PermissionSnapshot(
      authorization: .denied, lockScreen: .enabled, notificationCenter: .enabled, alertStyle: .enabled,
      timeSensitive: .disabled)
    #expect(snapshot.isOff)
    #expect(!snapshot.timeSensitiveOff)
  }
}

@Suite struct IsProblemTests {
  static let allStatuses: [NotificationStatus] = [
    .removedByServer, .needsPermission, .unavailableOnServer, .registrationFailed,
    .refreshOverdue(lastSuccess: nil), .refreshOverdue(lastSuccess: Date(timeIntervalSince1970: 1_700_000_000)),
    .preferencesPendingSync, .settingUp, .on, .off,
  ]

  /// Exhaustive: a new case fails to compile here until it is listed above.
  static func caseName(_ status: NotificationStatus) -> String {
    switch status {
    case .removedByServer: "removedByServer"
    case .needsPermission: "needsPermission"
    case .unavailableOnServer: "unavailableOnServer"
    case .registrationFailed: "registrationFailed"
    case .refreshOverdue: "refreshOverdue"
    case .preferencesPendingSync: "preferencesPendingSync"
    case .settingUp: "settingUp"
    case .on: "on"
    case .off: "off"
    }
  }

  @Test("The list covers every case")
  func listIsComplete() {
    #expect(Set(Self.allStatuses.map(Self.caseName)).count == 9)
  }

  @Test("Exactly five problem cases")
  func exactlyFiveProblems() {
    let problems = Set(Self.allStatuses.filter(\.isProblem).map(Self.caseName))
    #expect(problems == ["removedByServer", "needsPermission", "unavailableOnServer", "registrationFailed", "refreshOverdue"])
  }

  @Test("Both refreshOverdue variants are problems")
  func overdueVariants() {
    #expect(NotificationStatus.refreshOverdue(lastSuccess: nil).isProblem)
    #expect(NotificationStatus.refreshOverdue(lastSuccess: .distantPast).isProblem)
  }
}

@Suite struct ForcesRegistrationFailedTests {
  @Test("Only apnsUnavailable and storage force registrationFailed")
  func onlyHardCodes() {
    let all: [RegistrationErrorCode] = [
      .unreachable, .timeout, .pushUnavailable, .serverError, .decoding, .certificateUntrusted, .nonPulse,
      .apnsUnavailable, .storage,
    ]
    #expect(Set(all.filter(\.forcesRegistrationFailed)) == [.apnsUnavailable, .storage])
  }
}
