import Foundation
import NotificationsCore
import Testing
import UserNotifications
@testable import Notifications

struct ActionContributor: NotificationCategoryContributor {
  let category: NotificationCategoryID
  let identifiers: [String]
  func actions(for category: NotificationCategoryID) -> [UNNotificationAction] {
    category == self.category
      ? identifiers.map { UNNotificationAction(identifier: $0, title: $0, options: []) } : []
  }
}

@MainActor
@Suite("CategoryRegistrar")
struct CategoryRegistrarTests {
  static let ids: Set<String> = ["PULSE_ALERT_FIRING", "PULSE_ALERT_RESOLVED", "PULSE_ALERT_SUMMARY", "PULSE_TEST"]

  func byID(_ categories: Set<UNNotificationCategory>) -> [String: UNNotificationCategory] {
    Dictionary(uniqueKeysWithValues: categories.map { ($0.identifier, $0) })
  }

  @Test("Exactly four identifiers, with no actions, intents or options")
  func fourBare() {
    let categories = CategoryRegistrar.categories(contributors: [])
    #expect(categories.count == 4)
    #expect(Set(categories.map(\.identifier)) == Self.ids)
    for category in categories {
      #expect(category.actions.isEmpty)
      #expect(category.intentIdentifiers.isEmpty)
      #expect(category.options == [])
    }
  }

  @Test("A contributor's action appears only on its category")
  func contributorScoped() throws {
    let categories = byID(CategoryRegistrar.categories(
      contributors: [ActionContributor(category: .alertFiring, identifiers: ["PULSE_ACK"])]))
    #expect(categories.count == 4)
    #expect(try #require(categories["PULSE_ALERT_FIRING"]).actions.map(\.identifier) == ["PULSE_ACK"])
    for id in Self.ids.subtracting(["PULSE_ALERT_FIRING"]) {
      #expect(try #require(categories[id]).actions.isEmpty, "\(id)")
    }
  }

  @Test("Duplicate action identifiers are de-duplicated, first wins, in registration order")
  func duplicates() throws {
    let categories = byID(CategoryRegistrar.categories(contributors: [
      ActionContributor(category: .alertFiring, identifiers: ["A", "B", "A"]),
      ActionContributor(category: .alertFiring, identifiers: ["B", "C"]),
    ]))
    #expect(try #require(categories["PULSE_ALERT_FIRING"]).actions.map(\.identifier) == ["A", "B", "C"])
  }

  @Test("apply and register re-set the same four identifiers")
  func registerResets() {
    let center = StubNotificationCenterClient(permission: .grantedForStub)
    let registrar = CategoryRegistrar(center: center)
    registrar.apply()
    registrar.register(ActionContributor(category: .test, identifiers: ["X"]))
    registrar.register(ActionContributor(category: .alertSummary, identifiers: ["Y"]))
    #expect(center.calls.categoryIDs == [Self.ids, Self.ids, Self.ids])
    #expect(registrar.contributors.count == 2)
  }
}
