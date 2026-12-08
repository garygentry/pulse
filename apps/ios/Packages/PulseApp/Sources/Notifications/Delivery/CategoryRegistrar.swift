import NotificationsCore
import OSLog
import PulseKit
@preconcurrency import UserNotifications

/// Supplies actions for the Pulse notification categories. Contributors never rename or add categories.
public protocol NotificationCategoryContributor: Sendable {
  func actions(for category: NotificationCategoryID) -> [UNNotificationAction]
}

/// Registers the four Pulse categories. Every call registers all four, always with the `NotificationCategoryID`
/// identifiers, so a contributor attaches actions without renaming or re-registering anything. The system shows an
/// unknown category without actions.
///
/// Concurrency: `@MainActor`.
@MainActor
final class CategoryRegistrar {
  private let center: any NotificationCenterClient
  /// In registration order; actions are concatenated in this order.
  private(set) var contributors: [any NotificationCategoryContributor] = []

  init(center: any NotificationCenterClient) { self.center = center }

  /// Adds a contributor and re-sets at once.
  func register(_ contributor: any NotificationCategoryContributor) {
    contributors.append(contributor)
    apply()
  }

  func apply() { center.setCategories(Self.categories(contributors: contributors)) }

  /// Pure. One category per id, with no intent identifiers and no options. Actions are de-duplicated by
  /// `identifier`, first wins; a duplicate is logged at fault level.
  nonisolated static func categories(contributors: [any NotificationCategoryContributor])
    -> Set<UNNotificationCategory> {
    Set(NotificationCategoryID.allCases.map { id in
      var seen = Set<String>()
      var actions: [UNNotificationAction] = []
      for contributor in contributors {
        for action in contributor.actions(for: id) {
          if seen.insert(action.identifier).inserted {
            actions.append(action)
          } else {
            let category = id.rawValue
            PushLog.logger.fault("push.category.duplicateAction category=\(category, privacy: .public)")
          }
        }
      }
      return UNNotificationCategory(identifier: id.rawValue, actions: actions, intentIdentifiers: [], options: [])
    })
  }
}
