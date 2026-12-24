import SwiftUI

extension View {
  /// Apply to the content of a sheet the app presents over the tab shell. The router holds app routes until the sheet
  /// has left the screen, so no screen is pushed underneath a sheet that is still going away.
  public func holdsAppRoutesWhileOnScreen() -> some View { modifier(RouteHoldingSheet()) }

  /// Apply to the content of a sheet that a section or detail presents. An app route closes the sheet and is delivered
  /// once it has left the screen; otherwise the sheet would stay on top of the route's screen.
  public func closesForAppRoutes() -> some View { modifier(RouteClosedSheet()) }

  /// As `closesForAppRoutes()`, for an alert or confirmation dialog, whose content cannot carry a modifier. Apply to
  /// the view that presents it, with the binding that presents it; setting that to `false` must close the dialog.
  public func closesForAppRoutes(isPresented: Binding<Bool>) -> some View {
    modifier(RouteClosedDialog(isPresented: isPresented))
  }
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

private struct RouteClosedSheet: ViewModifier {
  @Environment(Router.self) private var router: Router?
  @Environment(\.dismiss) private var dismiss
  @State private var id = UUID()

  func body(content: Content) -> some View {
    content
      .onAppear { router?.screenPresentationAppeared(id) { dismiss() } }
      .onDisappear { router?.screenPresentationDisappeared(id) }
  }
}

private struct RouteClosedDialog: ViewModifier {
  @Binding var isPresented: Bool
  @Environment(Router.self) private var router: Router?
  /// The dialog on screen; a new one per presentation, so an earlier one's end does not count for it.
  @State private var id: UUID?

  func body(content: Content) -> some View {
    content
      .onChange(of: isPresented, initial: true) { _, isPresented in
        closed()
        guard isPresented else { return }
        let new = UUID()
        id = new
        router?.screenPresentationAppeared(new) { self.isPresented = false }
      }
      .onDisappear { closed() }
  }

  private func closed() {
    guard let id else { return }
    router?.screenDialogClosing(id)
    self.id = nil
  }
}
