import Foundation
import UIKit

/// Receives APNs results. The notifications coordinator conforms; the app delegate's callbacks are forwarded to it.
@MainActor public protocol APNsTokenSink: AnyObject {
  func didReceiveAPNsToken(_ token: Data)
  func didFailAPNs(_ error: any Error)
}

/// Registers the app for remote notifications.
public protocol RemoteRegistrar: Sendable {
  /// Live: `UIApplication.shared.registerForRemoteNotifications()`. Idempotent.
  @MainActor func register()
  /// Gives the registrar a sink. Live ignores it (tokens come through the app delegate); stubs deliver to it.
  @MainActor func attach(sink: any APNsTokenSink)
}

extension RemoteRegistrar {
  @MainActor public func attach(sink: any APNsTokenSink) {}
}

/// The system registrar.
public struct LiveRemoteRegistrar: RemoteRegistrar {
  public init() {}
  @MainActor public func register() { UIApplication.shared.registerForRemoteNotifications() }
}
