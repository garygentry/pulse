import SwiftUI

extension View {
  /// Apply to the content of a sheet the app presents over the tab shell. The router holds app routes until the sheet
  /// has left the screen, so no screen is pushed underneath a sheet that is still going away.
  public func holdsAppRoutesWhileOnScreen() -> some View { modifier(RouteHoldingSheet()) }
}

private struct RouteHoldingSheet: ViewModifier {
  /// Optional, so previews and hosts without a router keep working.
  @Environment(Router.self) private var router: Router?

  func body(content: Content) -> some View {
    content
      .onAppear { router?.sheetAppeared() }
      .onDisappear { router?.sheetDisappeared() }
  }
}
