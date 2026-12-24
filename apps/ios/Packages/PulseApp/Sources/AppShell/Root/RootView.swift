import ConnectionStore
import SwiftUI

/// The app's root. Shows the injected onboarding view when there are no saved servers, otherwise the five-section
/// tab shell. Also hosts the router's alert, switch confirmation, switcher sheet and switch banner, so they are
/// presentable in every mode.
///
/// Environment requirements: `ConnectionStore` and `Router` via `.environment(_:)`, `SectionRegistry` via
/// `\.sectionRegistry`. Missing Observable objects trap in SwiftUI (composition error); a missing registry renders
/// placeholders.
public struct RootView<Onboarding: View>: View {
  @Environment(ConnectionStore.self) private var store
  @Environment(Router.self) private var router
  @Environment(\.sectionRegistry) private var sections
  /// Optional, so hosts and previews without a notice center keep working; a missing center shows no banner.
  @Environment(NoticeCenter.self) private var notices: NoticeCenter?
  private let onboarding: @MainActor () -> Onboarding
  /// The full window height (safe areas included), so the notice banner can bound itself at accessibility sizes.
  @State private var windowHeight: CGFloat?

  /// - Parameter onboarding: the onboarding root, built by the app target. The only reachable UI when the saved
  ///   list is empty.
  public init(@ViewBuilder onboarding: @escaping @MainActor () -> Onboarding) {
    self.onboarding = onboarding
  }

  private var readiness: ShellReadiness {
    ShellReadiness(isLoaded: store.isLoaded, hasServers: !store.servers.isEmpty)
  }

  public var body: some View {
    Group {
      switch readiness {
      case .launching: LaunchingView()
      case .onboarding: onboarding()
      case .ready: TabRoot(sections: sections)
      }
    }
    .onChange(of: readiness, initial: true) { _, value in router.setReadiness(value) }
    .onChange(of: store.active?.id, initial: true) { _, id in router.noteActiveServer(id) }
    .modifier(RouterPresentation(router: router))
    .onGeometryChange(for: CGFloat.self) { proxy in
      proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
    } action: { windowHeight = $0 }
    // After RouterPresentation, so the switch banner sits below the notice. An inset (not an overlay) keeps a
    // persistent notice from covering navigation bars.
    .safeAreaInset(edge: .top, spacing: 0) {
      if let notices { NoticeHost(center: notices, windowHeight: windowHeight) }
    }
  }
}

extension ShellReadiness {
  /// The root mode for the store's load state and saved list.
  init(isLoaded: Bool, hasServers: Bool) {
    self = !isLoaded ? .launching : (hasServers ? .ready : .onboarding)
  }
}

/// Shown until the saved list has been read.
struct LaunchingView: View {
  var body: some View {
    ProgressView()
      .accessibilityLabel(Text(ShellStrings.launchingLabel))
      .accessibilityIdentifier("launching")
      .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

/// The router's overlays: failure alert, switch question, server switcher sheet and switch banner.
struct RouterPresentation: ViewModifier {
  @Bindable var router: Router
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  func body(content: Content) -> some View {
    content
      .alert(Text(router.alert?.title ?? ShellStrings.routeAlertTitle), isPresented: alertPresented,
             presenting: router.alert) { alert in
        Button(role: .cancel) { router.alert = nil } label: { Text(ShellStrings.routeAlertOK) }
          .accessibilityIdentifier("\(alert.accessibilityIdentifier).ok")
      } message: { alert in
        Text(alert.message)
          .accessibilityIdentifier(alert.accessibilityIdentifier)
      }
      .confirmationDialog(Text(ShellStrings.routeSwitchTitle), isPresented: switchQuestionPresented,
                          titleVisibility: .visible, presenting: router.switchConfirmation) { _ in
        Button { router.confirmSwitch() } label: { Text(ShellStrings.routeSwitchConfirm) }
        Button(role: .cancel) { router.declineSwitch() } label: { Text(ShellStrings.routeSwitchCancel) }
      } message: { confirmation in
        Text(ShellStrings.routeSwitchMessage(nickname: confirmation.server.nickname,
                                             address: confirmation.server.baseURL.absoluteString))
      }
      // A route closes both and is delivered once they have left: a screen pushed under one of them can stay blank, and
      // one left open would cover the route's screen.
      .closesForAppRoutes(isPresented: alertPresented)
      .closesForAppRoutes(isPresented: switchQuestionPresented)
      .sheet(isPresented: $router.isSwitcherPresented, onDismiss: { router.switcherDidDismiss() }) {
        ServerSwitcher()
          .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
          .holdsAppRoutesWhileOnScreen()
      }
      .overlay(alignment: .top) {
        if let banner = router.banner {
          SwitchBanner(nickname: banner.nickname)
            .id(banner.id)
            .padding(.top, 4)
            .transition(.opacity)
        }
      }
      .animation(.default, value: router.banner)
  }

  private var alertPresented: Binding<Bool> {
    Binding(get: { router.alert != nil }, set: { if !$0 { router.alert = nil } })
  }

  /// Any dismissal other than the two buttons counts as declining.
  private var switchQuestionPresented: Binding<Bool> {
    Binding(
      get: { router.switchConfirmation != nil },
      set: { presented in
        if !presented, router.switchConfirmation != nil { router.declineSwitch() }
      })
  }
}
