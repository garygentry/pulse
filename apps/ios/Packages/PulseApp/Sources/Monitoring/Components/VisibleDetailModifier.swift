import SwiftUI

extension View {
  /// Marks `destination` as the session's visible detail while this view is on screen, so failure entries and the
  /// foreground refetch name the detail. A detail pushed on top takes over; leaving clears only this view's mark.
  func monitoringVisibleDetail(_ destination: MonitoringDestination, session: MonitoringSession) -> some View {
    onAppear { session.visibleDetail = destination }
      .onDisappear { if session.visibleDetail == destination { session.visibleDetail = nil } }
  }
}
