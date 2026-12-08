import Foundation
import NotificationsCore
import Testing

/// A silent-failure row: the inputs it sets over the healthy base, and the status it must resolve to.
struct SilentFailureRow: Sendable, CustomTestStringConvertible {
  let id: String
  let apply: @Sendable (inout StatusInputs) -> Void
  let expected: NotificationStatus

  var testDescription: String { id }

  static func permission(_ authorization: PermissionSnapshot.Authorization) -> PermissionSnapshot {
    PermissionSnapshot(
      authorization: authorization, lockScreen: .enabled, notificationCenter: .enabled, alertStyle: .enabled,
      timeSensitive: .enabled)
  }
}

/// The toggles crossed with every row. They are applied before the row, so a row that pins one of them (S6 pins
/// `registrationInFlight = false`) keeps its own condition.
struct StatusToggles: Sendable, CustomTestStringConvertible {
  let preferencesPending: Bool
  let registrationInFlight: Bool

  var testDescription: String { "pending=\(preferencesPending) inFlight=\(registrationInFlight)" }

  static let all: [StatusToggles] = [
    .init(preferencesPending: false, registrationInFlight: false),
    .init(preferencesPending: true, registrationInFlight: false),
    .init(preferencesPending: false, registrationInFlight: true),
    .init(preferencesPending: true, registrationInFlight: true),
  ]
}

@Suite struct StatusSilentFailureTests {
  static let now = StatusFixtures.now
  static let day = StatusFixtures.day
  static let overdueRefresh = now.addingTimeInterval(-14 * day - 1)
  static let oldRegistration = now.addingTimeInterval(-15 * day)

  nonisolated static let rows: [SilentFailureRow] = [
    .init(id: "S1 revoked", apply: { $0.hasPairing = false; $0.removedNoticePending = true }, expected: .removedByServer),
    .init(id: "S2 denied", apply: { $0.permission = SilentFailureRow.permission(.denied) }, expected: .needsPermission),
    .init(
      id: "S3 reinstall reset", apply: { $0.permission = SilentFailureRow.permission(.notDetermined) },
      expected: .needsPermission),
    .init(
      id: "S4 every presentation off",
      apply: {
        $0.permission = PermissionSnapshot(
          authorization: .authorized, lockScreen: .disabled, notificationCenter: .disabled, alertStyle: .disabled,
          timeSensitive: .enabled)
      }, expected: .needsPermission),
    .init(id: "S5 capability suspended", apply: { $0.capabilitySuspended = true }, expected: .unavailableOnServer),
    .init(
      id: "S6 never registered, idle",
      apply: {
        $0.neverRegistered = true; $0.registrationInFlight = false; $0.lastRefreshAt = nil; $0.registeredAt = nil
      }, expected: .registrationFailed),
    .init(id: "S7 APNs unavailable", apply: { $0.hardFailure = true }, expected: .registrationFailed),
    .init(id: "S8 storage failed", apply: { $0.hardFailure = true }, expected: .registrationFailed),
    .init(id: "S9 dead APNs token", apply: { $0.tokenUnconfirmed = true }, expected: .registrationFailed),
    .init(
      id: "S10 no refresh for 14 d + 1 s", apply: { $0.lastRefreshAt = StatusSilentFailureTests.overdueRefresh },
      expected: .refreshOverdue(lastSuccess: overdueRefresh)),
    .init(
      id: "S11 never refreshed, registered 15 d ago",
      apply: { $0.lastRefreshAt = nil; $0.registeredAt = StatusSilentFailureTests.oldRegistration },
      expected: .refreshOverdue(lastSuccess: oldRegistration)),
    .init(
      id: "S12 registered, no dates", apply: { $0.lastRefreshAt = nil; $0.registeredAt = nil },
      expected: .refreshOverdue(lastSuccess: nil)),
    .init(
      id: "S13 denied and suspended",
      apply: { $0.permission = SilentFailureRow.permission(.denied); $0.capabilitySuspended = true },
      expected: .needsPermission),
    .init(
      id: "S14 suspended and dead token", apply: { $0.capabilitySuspended = true; $0.tokenUnconfirmed = true },
      expected: .unavailableOnServer),
  ]

  @Test("The table holds S1–S14")
  func tableIsComplete() {
    #expect(Self.rows.count == 14)
    #expect(Set(Self.rows.map { $0.id.split(separator: " ")[0] }).count == 14)
  }

  @Test("Every silent failure resolves to a problem", arguments: rows, StatusToggles.all)
  func silentFailure(row: SilentFailureRow, toggles: StatusToggles) {
    var inputs = StatusFixtures.healthy
    inputs.preferencesPending = toggles.preferencesPending
    inputs.registrationInFlight = toggles.registrationInFlight
    row.apply(&inputs)
    let status = StatusResolver.resolve(inputs)
    #expect(status == row.expected)
    #expect(status.isProblem)
  }
}

@Suite struct StatusHealthyTests {
  static let now = StatusFixtures.now
  static let day = StatusFixtures.day

  private func resolve(_ change: (inout StatusInputs) -> Void) -> NotificationStatus {
    var inputs = StatusFixtures.healthy
    change(&inputs)
    return StatusResolver.resolve(inputs)
  }

  @Test("The healthy base is on")
  func healthyIsOn() {
    let status = resolve { _ in }
    #expect(status == .on)
    #expect(!status.isProblem)
  }

  @Test("No pairing and no notice is off")
  func noPairingIsOff() {
    let status = resolve { $0.hasPairing = false; $0.removedNoticePending = false }
    #expect(status == .off)
    #expect(!status.isProblem)
  }

  @Test("A just-redeemed pairing with its PUT in flight is setting up", arguments: [false, true])
  func justRedeemedIsSettingUp(preferencesPending: Bool) {
    let status = resolve {
      $0.neverRegistered = true
      $0.registrationInFlight = true
      $0.lastRefreshAt = nil
      $0.registeredAt = nil
      $0.preferencesPending = preferencesPending
    }
    #expect(status == .settingUp)
    #expect(!status.isProblem)
  }

  @Test("A first PUT that failed, with a retry in flight, is setting up")
  func retryInFlightIsSettingUp() {
    let status = resolve {
      $0.neverRegistered = true; $0.registrationInFlight = true; $0.lastRefreshAt = nil; $0.registeredAt = nil
    }
    #expect(status == .settingUp)
  }

  @Test("Permission nil is not needsPermission")
  func permissionNilIsNotOff() {
    let status = resolve { $0.permission = nil }
    #expect(status != .needsPermission)
    #expect(status == .on)
    #expect(!status.isProblem)
  }

  @Test("Only Time Sensitive disabled is on, with the Time Sensitive note")
  func onlyTimeSensitiveOff() {
    let permission = PermissionSnapshot(
      authorization: .authorized, lockScreen: .enabled, notificationCenter: .enabled, alertStyle: .enabled,
      timeSensitive: .disabled)
    let status = resolve { $0.permission = permission }
    #expect(status == .on)
    #expect(permission.timeSensitiveOff)
    #expect(!permission.isOff)
    #expect(!status.isProblem)
  }

  @Test("Provisional and ephemeral authorisation are on", arguments: [
    PermissionSnapshot.Authorization.provisional, .ephemeral,
  ])
  func provisionalIsOn(authorization: PermissionSnapshot.Authorization) {
    let status = resolve {
      $0.permission = PermissionSnapshot(
        authorization: authorization, lockScreen: .enabled, notificationCenter: .enabled, alertStyle: .enabled,
        timeSensitive: .enabled)
    }
    #expect(status == .on)
  }

  @Test("Pending preferences on a healthy registration is pending sync")
  func pendingSync() {
    let status = resolve { $0.preferencesPending = true }
    #expect(status == .preferencesPendingSync)
    #expect(!status.isProblem)
  }

  @Test("A pairing with a pending removed notice is not removedByServer")
  func repairedBeforeDismissal() {
    let status = resolve { $0.removedNoticePending = true }
    #expect(status == .on)
  }

  @Test("A last success exactly 14 days ago is not overdue")
  func exactlyFourteenDays() {
    let status = resolve { $0.lastRefreshAt = StatusHealthyTests.now.addingTimeInterval(-14 * StatusHealthyTests.day) }
    #expect(status == .on)
  }

  @Test("A last success in the future is not overdue")
  func futureLastSuccess() {
    let status = resolve {
      $0.lastRefreshAt = StatusHealthyTests.now.addingTimeInterval(40 * StatusHealthyTests.day)
    }
    #expect(status == .on)
  }

  @Test("registeredAt stands in when lastRefreshAt is nil")
  func registeredAtFallback() {
    let status = resolve {
      $0.lastRefreshAt = nil; $0.registeredAt = StatusHealthyTests.now.addingTimeInterval(-2 * StatusHealthyTests.day)
    }
    #expect(status == .on)
  }
}
