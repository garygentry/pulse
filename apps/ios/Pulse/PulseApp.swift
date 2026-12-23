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
      #if DEBUG
      if env.showsWidgetGallery {
        // The debug widget gallery replaces the shell; start-up still runs, so the debug launch sequence holds.
        WidgetGalleryScreen()
          .task {
            env.widgetGalleryShown()
            await env.startOnce().value
          }
      } else {
        shell
      }
      #else
      shell
      #endif
    }
    .onChange(of: scenePhase) { _, phase in env.scenePhaseChanged(to: phase) }
  }

  /// The app shell: the root view with its presentations, link handling, start-up task and environment.
  private var shell: some View {
    RootView {
      OnboardingRoot()
    }
    .connectLinkConfirmation(env.onboarding)
    .sheet(isPresented: $env.isAddFlowPresented) {
      AddServerFlow { _ in env.isAddFlowPresented = false }
        .holdsAppRoutesWhileOnScreen()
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
      if DebugLiveActivityLink.isDebugLink(url) {
        env.handleDebugLiveActivityLink(url)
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
      env.router.openSystemURL(url)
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
}
