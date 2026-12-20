import SwiftUI
import AppShell
import Onboarding
import Monitoring
import Notifications
#if DEBUG
import OSLog
import PulseKit
import DebugSupport
#endif

/// The app entry point. One `WindowGroup`; multiple scenes are disabled in Info.plist, so there is exactly one
/// `AppEnvironment`, one `Router` and one navigation state per process.
@main
struct PulseApp: App {
  @UIApplicationDelegateAdaptor(PulseAppDelegate.self) private var appDelegate
  @State private var env = AppEnvironment.make()
  @Environment(\.scenePhase) private var scenePhase

  var body: some Scene {
    WindowGroup {
      RootView {
        OnboardingRoot()
      }
      .connectLinkConfirmation(env.onboarding)
      .sheet(isPresented: $env.isAddFlowPresented) {
        AddServerFlow { _ in env.isAddFlowPresented = false }
      }
      .modifier(NotificationsPresentations(notifications: env.notifications))
      .onChange(of: env.isAddFlowPresented || env.onboarding.isPresentingConfirmation
                  || env.notifications.isPresentingModal, initial: true) { _, modal in
        env.router.isAppModalPresented = modal
      }
      .onOpenURL { url in
        #if DEBUG
        if DebugPairLink.isPairLink(url) {
          env.handleDebugPairLink(url)
          return   // a debug link never reaches the router in Debug
        }
        if DebugNotifyLink.isDebugLink(url) {
          if let scenario = DebugNotifyLink.scenario(in: url) {
            Task { await env.debugInjector.inject(scenario: scenario) }
          } else {
            Logger.pulse(.notifications).notice("debug.notify.ignored reason=malformedLink")
          }
          return   // a debug link never reaches the router in Debug
        }
        #endif
        env.router.open(url, origin: .external)
      }
      .task { await env.startOnce().value }
      // Environment last (outermost), so every sheet attached above inherits it.
      .environment(env.onboarding)
      .environment(env.store)
      .environment(env.router)
      .environment(env.monitoring)
      .environment(env.notifications)
      .environment(env.notices)
      .environment(\.sectionRegistry, env.sections)
      .environment(\.addServerAction, AddServerAction { [env] in env.presentAddFlow() })
    }
    .onChange(of: scenePhase) { _, phase in env.scenePhaseChanged(to: phase) }
  }
}
