import Foundation
import NotificationsCore
import Testing

/// Fixed clock and permission values shared by the status suites.
enum StatusFixtures {
  static let now = Date(timeIntervalSince1970: 1_800_000_000)
  static let day: TimeInterval = 24 * 60 * 60

  static let granted = PermissionSnapshot(
    authorization: .authorized, lockScreen: .enabled, notificationCenter: .enabled, alertStyle: .enabled,
    timeSensitive: .enabled)
  static let denied = PermissionSnapshot(
    authorization: .denied, lockScreen: .enabled, notificationCenter: .enabled, alertStyle: .enabled,
    timeSensitive: .enabled)

  /// A registered, healthy pairing: resolves to `.on`.
  static var healthy: StatusInputs {
    StatusInputs(
      hasPairing: true, permission: granted, capabilitySuspended: false, neverRegistered: false,
      registrationInFlight: false, hardFailure: false, tokenUnconfirmed: false,
      lastRefreshAt: now.addingTimeInterval(-1 * day), registeredAt: now.addingTimeInterval(-30 * day),
      preferencesPending: false, removedNoticePending: false, now: now)
  }
}

/// The overdue axis of the precedence product.
enum OverdueCase: String, CaseIterable, Sendable, CustomTestStringConvertible {
  case fresh, exactlyFourteenDays, fourteenDaysPlusOneSecond, bothNil

  var testDescription: String { rawValue }

  /// `(lastRefreshAt, registeredAt)`.
  var dates: (Date?, Date?) {
    let now = StatusFixtures.now
    let day = StatusFixtures.day
    switch self {
    case .fresh: return (now.addingTimeInterval(-3 * day), now.addingTimeInterval(-30 * day))
    case .exactlyFourteenDays: return (now.addingTimeInterval(-14 * day), now.addingTimeInterval(-30 * day))
    case .fourteenDaysPlusOneSecond: return (now.addingTimeInterval(-14 * day - 1), now.addingTimeInterval(-30 * day))
    case .bothNil: return (nil, nil)
    }
  }
}

/// One point of the product: the nine booleans plus the overdue case.
struct PrecedenceCase: CustomStringConvertible {
  var hasPairing: Bool
  var removedNoticePending: Bool
  var permissionOff: Bool
  var capabilitySuspended: Bool
  var hardFailure: Bool
  var tokenUnconfirmed: Bool
  var neverRegistered: Bool
  var registrationInFlight: Bool
  var preferencesPending: Bool
  var overdue: OverdueCase

  init(mask: Int, overdue: OverdueCase) {
    func bit(_ n: Int) -> Bool { mask & (1 << n) != 0 }
    hasPairing = bit(0)
    removedNoticePending = bit(1)
    permissionOff = bit(2)
    capabilitySuspended = bit(3)
    hardFailure = bit(4)
    tokenUnconfirmed = bit(5)
    neverRegistered = bit(6)
    registrationInFlight = bit(7)
    preferencesPending = bit(8)
    self.overdue = overdue
  }

  var inputs: StatusInputs {
    let (lastRefreshAt, registeredAt) = overdue.dates
    return StatusInputs(
      hasPairing: hasPairing, permission: permissionOff ? StatusFixtures.denied : StatusFixtures.granted,
      capabilitySuspended: capabilitySuspended, neverRegistered: neverRegistered,
      registrationInFlight: registrationInFlight, hardFailure: hardFailure, tokenUnconfirmed: tokenUnconfirmed,
      lastRefreshAt: lastRefreshAt, registeredAt: registeredAt, preferencesPending: preferencesPending,
      removedNoticePending: removedNoticePending, now: StatusFixtures.now)
  }

  var description: String {
    "pairing=\(hasPairing) notice=\(removedNoticePending) permOff=\(permissionOff) suspended=\(capabilitySuspended) "
      + "hard=\(hardFailure) tokenUnconfirmed=\(tokenUnconfirmed) never=\(neverRegistered) "
      + "inFlight=\(registrationInFlight) pending=\(preferencesPending) overdue=\(overdue.rawValue)"
  }
}

@Suite struct StatusPrecedenceTests {
  /// The reference order, written as data: the first predicate that holds names the status. Deliberately independent
  /// of the resolver's `if` chain.
  nonisolated static let reference: [(String, @Sendable (PrecedenceCase) -> Bool, @Sendable (PrecedenceCase) -> NotificationStatus)] = [
    ("removed notice", { !$0.hasPairing && $0.removedNoticePending }, { _ in .removedByServer }),
    ("no pairing", { !$0.hasPairing }, { _ in .off }),
    ("permission off", { $0.permissionOff }, { _ in .needsPermission }),
    ("capability suspended", { $0.capabilitySuspended }, { _ in .unavailableOnServer }),
    ("hard failure", { $0.hardFailure }, { _ in .registrationFailed }),
    ("token unconfirmed", { $0.tokenUnconfirmed }, { _ in .registrationFailed }),
    ("never registered, idle", { $0.neverRegistered && !$0.registrationInFlight }, { _ in .registrationFailed }),
    ("registered, no dates", { !$0.neverRegistered && $0.overdue == .bothNil }, { _ in .refreshOverdue(lastSuccess: nil) }),
    (
      "registered, over 14 days", { !$0.neverRegistered && $0.overdue == .fourteenDaysPlusOneSecond },
      { $0.overdue.dates.0.map { .refreshOverdue(lastSuccess: $0) } ?? .refreshOverdue(lastSuccess: nil) }
    ),
    ("pending sync", { $0.preferencesPending && !$0.neverRegistered }, { _ in .preferencesPendingSync }),
    ("setting up", { $0.neverRegistered }, { _ in .settingUp }),
    ("healthy", { _ in true }, { _ in .on }),
  ]

  static func expected(_ point: PrecedenceCase) -> NotificationStatus {
    for (_, holds, status) in reference where holds(point) { return status(point) }
    Issue.record("reference has no catch-all")
    return .off
  }

  @Test("Every boolean combination matches the reference order", arguments: OverdueCase.allCases)
  func everyCombination(overdue: OverdueCase) {
    var checked = 0
    for mask in 0..<(1 << 9) {
      let point = PrecedenceCase(mask: mask, overdue: overdue)
      #expect(StatusResolver.resolve(point.inputs) == Self.expected(point), "\(point)")
      checked += 1
    }
    #expect(checked == 512)
  }

  @Test("The product is 2048 cases and reaches every status kind")
  func coversEveryStatus() {
    var seen: Set<String> = []
    var count = 0
    for overdue in OverdueCase.allCases {
      for mask in 0..<(1 << 9) {
        count += 1
        switch StatusResolver.resolve(PrecedenceCase(mask: mask, overdue: overdue).inputs) {
        case .removedByServer: seen.insert("removedByServer")
        case .needsPermission: seen.insert("needsPermission")
        case .unavailableOnServer: seen.insert("unavailableOnServer")
        case .registrationFailed: seen.insert("registrationFailed")
        case .refreshOverdue(let last): seen.insert(last == nil ? "refreshOverdue(nil)" : "refreshOverdue(date)")
        case .preferencesPendingSync: seen.insert("preferencesPendingSync")
        case .settingUp: seen.insert("settingUp")
        case .on: seen.insert("on")
        case .off: seen.insert("off")
        }
      }
    }
    #expect(count == 2048)
    #expect(seen.count == 10)
  }

  @Test("overdueAfter is 14 days")
  func overdueAfter() {
    #expect(StatusResolver.overdueAfter == 1_209_600)
  }
}
