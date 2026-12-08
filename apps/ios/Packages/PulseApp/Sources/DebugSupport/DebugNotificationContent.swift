#if DEBUG
import Foundation
import PulseKit
import UserNotifications

/// Builds the local-notification content for a fixture spec. Debug only. Pure: no center, no I/O.
public enum DebugNotificationContent {
  /// Title, body and category verbatim; the resolved interruption level; the default sound when the spec plays one;
  /// the badge when the spec has one (else unchanged); `userInfo` from the spec's JSON. The request identifier is
  /// `spec.identifier`, set by the caller.
  public static func make(from spec: DebugNotificationSpec) -> UNMutableNotificationContent {
    let content = UNMutableNotificationContent()
    content.title = spec.title
    content.body = spec.body
    content.categoryIdentifier = spec.categoryIdentifier
    content.interruptionLevel = switch spec.interruptionLevel {
    case .passive: .passive
    case .active: .active
    case .timeSensitive: .timeSensitive
    }
    content.sound = spec.playsSound ? .default : nil
    content.badge = spec.badge.map { NSNumber(value: $0) }
    content.userInfo = (try? JSONSerialization.jsonObject(with: spec.userInfoJSON)) as? [AnyHashable: Any] ?? [:]
    return content
  }
}
#endif
