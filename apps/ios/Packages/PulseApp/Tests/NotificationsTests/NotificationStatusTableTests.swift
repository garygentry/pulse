import AppShell
import Foundation
import NotificationsCore
import Testing
import UIKit
@testable import Notifications

/// Every status, both `refreshOverdue` variants included.
enum NotificationStatusFixtures {
  static let allStatuses: [NotificationStatus] = [
    .removedByServer, .needsPermission, .unavailableOnServer, .registrationFailed,
    .refreshOverdue(lastSuccess: nil), .refreshOverdue(lastSuccess: Date(timeIntervalSince1970: 1_700_000_000)),
    .preferencesPendingSync, .settingUp, .on, .off,
  ]

  /// Exhaustive by construction: a new case breaks compilation here.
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
}

@Suite("Notification status table")
struct NotificationStatusTableTests {
  typealias Row = (tone: Tone, symbol: String, variant: StatusVariant, label: LocalizedStringResource)

  /// The expected table, written out literally (not derived from the implementation).
  static let rows: [String: Row] = [
    "removedByServer": (.danger, "xmark.octagon", .soft, NotificationsStrings.statusRemoved),
    "needsPermission": (.warn, "bell.slash", .soft, NotificationsStrings.statusNeedsPermission),
    "unavailableOnServer": (.warn, "exclamationmark.triangle", .soft, NotificationsStrings.statusUnavailable),
    "registrationFailed": (.danger, "exclamationmark.octagon", .soft, NotificationsStrings.statusRegistrationFailed),
    "refreshOverdue": (.warn, "clock.badge.exclamationmark", .soft, NotificationsStrings.statusRefreshOverdue),
    "preferencesPendingSync": (.pending, "arrow.triangle.2.circlepath", .soft, NotificationsStrings.statusPendingSync),
    "settingUp": (.pending, "hourglass", .soft, NotificationsStrings.statusSettingUp),
    "on": (.ok, "checkmark.circle", .soft, NotificationsStrings.statusOn(server: "Home")),
    "off": (.neutral, "minus.circle", .outline, NotificationsStrings.statusOff),
  ]

  @Test(arguments: NotificationStatusFixtures.allStatuses)
  func rows(_ status: NotificationStatus) throws {
    let name = NotificationStatusFixtures.caseName(status)
    let row = try #require(Self.rows[name], "\(name): no expected row")
    let p = NotificationStatusTable.presentation(status, serverName: "Home")
    #expect(p.tone == row.tone, "\(name): tone")
    #expect(p.symbol == row.symbol, "\(name): symbol")
    #expect(p.variant == row.variant, "\(name): variant")
    #expect(p.label == row.label, "\(name): label")
  }

  @Test(arguments: NotificationStatusFixtures.allStatuses)
  func problemToneRule(_ status: NotificationStatus) {
    let tone = NotificationStatusTable.presentation(status, serverName: nil).tone
    #expect((tone == .danger || tone == .warn) == status.isProblem)
  }

  @Test func symbolsDistinct() {
    let symbols = Set(NotificationStatusFixtures.allStatuses.map {
      NotificationStatusTable.presentation($0, serverName: nil).symbol
    })
    #expect(symbols.count == 9)
  }

  @Test(arguments: NotificationStatusFixtures.allStatuses)
  func symbolsExist(_ status: NotificationStatus) {
    let symbol = NotificationStatusTable.presentation(status, serverName: nil).symbol
    #expect(UIImage(systemName: symbol) != nil, "\(symbol) is not an SF Symbol")
  }

  @Test func onLabel() {
    #expect(NotificationStatusTable.onLabel("Home") == NotificationsStrings.statusOn(server: "Home"))
    #expect(NotificationStatusTable.onLabel("  Home ") == NotificationsStrings.statusOn(server: "Home"))
    for blank in [nil, "", "  ", "\n\t"] as [String?] {
      #expect(NotificationStatusTable.onLabel(blank) == NotificationsStrings.statusOnUnnamed)
      #expect(NotificationStatusTable.presentation(.on, serverName: blank).label
              == NotificationsStrings.statusOnUnnamed)
    }
    #expect(NotificationStatusTable.presentation(.on, serverName: "Home").label
            == NotificationsStrings.statusOn(server: "Home"))
    for status in NotificationStatusFixtures.allStatuses where status != .on {
      #expect(NotificationStatusTable.presentation(status, serverName: "Home")
              == NotificationStatusTable.presentation(status, serverName: nil))
    }
  }

  @Test func exhaustiveCoverage() {
    #expect(!NotificationStatusFixtures.allStatuses.isEmpty)
    let names = Set(NotificationStatusFixtures.allStatuses.map(NotificationStatusFixtures.caseName))
    #expect(names == Set(Self.rows.keys))
    #expect(names.count == 9)
    #expect(NotificationStatusFixtures.allStatuses.filter(\.isProblem).count == 6)  // both refreshOverdue variants
  }
}

@Suite("Notification status label")
struct NotificationStatusLabelTests {
  @Test func identifierKeyUnique() {
    let keys = NotificationStatusFixtures.allStatuses.map(\.identifierKey)
    #expect(Set(keys).count == 9)
  }

  @Test func identifierKeyValues() {
    #expect(Set(NotificationStatusFixtures.allStatuses.map(\.identifierKey)) == [
      "removedByServer", "needsPermission", "unavailableOnServer", "registrationFailed", "refreshOverdue",
      "preferencesPendingSync", "settingUp", "on", "off",
    ])
    #expect(NotificationStatus.refreshOverdue(lastSuccess: nil).identifierKey == "refreshOverdue")
    #expect(NotificationStatus.refreshOverdue(lastSuccess: Date(timeIntervalSince1970: 0)).identifierKey
            == "refreshOverdue")
  }
}
