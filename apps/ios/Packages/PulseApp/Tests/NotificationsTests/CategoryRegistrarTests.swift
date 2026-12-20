import Foundation
import Synchronization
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

  @Test("reapplyCategories re-sets the four categories from the contributors' current state")
  func reapplyCategoriesReSetsFromCurrentContributors() async throws {
    let pairing = await PairingHarness()
    let (tap, _, _) = TapFixtures.make()
    let center = StubNotificationCenterClient(permission: .grantedForStub)
    let suiteName = "t.\(UUID())"
    defer { UserDefaults().removePersistentDomain(forName: suiteName) }
    let coordinator = CoordinatorParts.make(store: pairing.store, pairing: pairing.flow, tapRouter: tap,
                                            center: center, suiteName: suiteName)
    let contributor = SwitchableContributor()
    coordinator.register(categoryContributor: contributor)
    let before = center.calls.categoryIDs.count
    #expect(CategoryRegistrar.categories(contributors: coordinator.categories.contributors)
      .first { $0.identifier == "PULSE_ALERT_FIRING" }?.actions.isEmpty == true)

    contributor.set(["PULSE_ACK"])
    coordinator.reapplyCategories()
    #expect(center.calls.categoryIDs.count == before + 1)
    #expect(center.calls.categoryIDs.last == Self.ids)
    let firing = try #require(CategoryRegistrar.categories(contributors: coordinator.categories.contributors)
      .first { $0.identifier == "PULSE_ALERT_FIRING" })
    #expect(firing.actions.map(\.identifier) == ["PULSE_ACK"])
  }
}

/// A contributor whose firing actions change at run time, like a write-hint driven one.
final class SwitchableContributor: NotificationCategoryContributor {
  private let identifiers = Mutex<[String]>([])
  func set(_ ids: [String]) { identifiers.withLock { $0 = ids } }
  func actions(for category: NotificationCategoryID) -> [UNNotificationAction] {
    guard category == .alertFiring else { return [] }
    return identifiers.withLock { $0 }.map { UNNotificationAction(identifier: $0, title: $0, options: []) }
  }
}
