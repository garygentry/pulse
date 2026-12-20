import Foundation
import OSLog
import PulseKit
@preconcurrency import UserNotifications
import WidgetKit

/// Pass-through notification service extension: nudges the widgets when a Pulse alert notification arrives.
/// It never alters the content and never touches the network, the app group or the Keychain.
///
/// Concurrency: not `Sendable`. `lock` guards `pending`, so the handler runs exactly once even if
/// `serviceExtensionTimeWillExpire` races `didReceive`.
final class NotificationService: UNNotificationServiceExtension {
  private let lock = NSLock()
  private var pending: (handler: (UNNotificationContent) -> Void, content: UNNotificationContent)?

  override func didReceive(_ request: UNNotificationRequest,
                           withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
    lock.withLock { pending = (contentHandler, request.content) }
    Logger.pulse(.glance).debug("glance.nse.received")
    // First: an asynchronous request that returns at once.
    WidgetCenter.shared.reloadAllTimelines()
    deliver()
  }

  override func serviceExtensionTimeWillExpire() {
    deliver()
  }

  /// Calls the stored handler with the unmodified content, once.
  private func deliver() {
    let next = lock.withLock { () -> (handler: (UNNotificationContent) -> Void, content: UNNotificationContent)? in
      defer { pending = nil }
      return pending
    }
    if let next { next.handler(next.content) }
  }
}
