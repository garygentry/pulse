import Foundation
import UIKit

/// Device facts the pairing flow and Settings need.
public protocol DeviceInfo: Sendable {
  /// `UIDevice.current.model`; the pairing flow sanitises it into a display name.
  @MainActor var model: String { get }
  /// The app's notification settings page in iOS Settings.
  @MainActor var notificationSettingsURL: URL? { get }
}

/// Reads UIKit.
struct LiveDeviceInfo: DeviceInfo {
  @MainActor var model: String { UIDevice.current.model }
  @MainActor var notificationSettingsURL: URL? { URL(string: UIApplication.openNotificationSettingsURLString) }
}
