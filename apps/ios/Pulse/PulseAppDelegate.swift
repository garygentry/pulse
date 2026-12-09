import Notifications
import UIKit

/// The UIKit application delegate, attached through `@UIApplicationDelegateAdaptor` in `PulseApp`.
///
/// It exists only for the callbacks SwiftUI's `App` lacks: launch-time registration of the notification-center
/// delegate, the background task and the categories, all of which must happen before launch completes, plus the APNs
/// token callbacks. It holds no state and makes no decisions. Everything is forwarded to
/// `NotificationsEntryPoint.shared`, which buffers until `AppEnvironment.make()` fills it.
///
/// The app handles no silent pushes, so the remote-notification fetch callback is deliberately not implemented.
///
/// Concurrency: `UIApplicationDelegate` is `@MainActor`, so every method here runs on the main actor.
final class PulseAppDelegate: NSObject, UIApplicationDelegate {
  private let entry = NotificationsEntryPoint.shared

  /// Sets the center delegate so a cold-launch tap is not lost, registers the background task and the base
  /// categories, and requests the APNs token again when push was on.
  func application(_ application: UIApplication,
                   didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
    entry.applicationDidFinishLaunching(registerForRemoteNotifications: {
      application.registerForRemoteNotifications()
    })
    return true
  }

  /// The APNs device token, forwarded unmodified. Never logged here.
  func application(_ application: UIApplication,
                   didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    entry.didReceiveAPNsToken(deviceToken)
  }

  /// APNs registration failed, for example on an unsigned simulator build.
  func application(_ application: UIApplication,
                   didFailToRegisterForRemoteNotificationsWithError error: any Error) {
    entry.didFailAPNs(error)
  }
}
