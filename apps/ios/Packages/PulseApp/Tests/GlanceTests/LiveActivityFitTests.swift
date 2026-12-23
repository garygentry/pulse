import PulseKit
import SwiftUI
import Testing
import UIKit
@testable import GlanceWidgetsUI

/// The system cuts the expanded Dynamic Island off at 160 points, so what does not fit is lost, buttons included.
/// Protects: the expanded Island's height for every status, current and stale, with and without Acknowledge, at each
/// text size a Live Activity is drawn at (the system stops at xxxLarge). Not covered: widths, and the Lock Screen
/// banner, whose rows choose what fits when they are drawn.
@MainActor
@Suite("The expanded Dynamic Island fits its height")
struct LiveActivityFitTests {
  /// The system's own margins around the regions plus its gap between them, measured on an iPhone 17.
  private static let systemSpace: CGFloat = 39
  private static let islandHeight: CGFloat = 160
  private static let width: CGFloat = 326

  nonisolated private static let states: [AlertActivityState] = [
    LiveActivityPresentationTests.state(.firing),
    LiveActivityPresentationTests.state(.acknowledged, ackBy: "Example Operator"),
    LiveActivityPresentationTests.state(.silenced, silencedUntil: "2026-01-02T14:00:00.000Z"),
    LiveActivityPresentationTests.state(.resolved, resolvedAt: "2026-01-01T11:30:00.000Z"),
  ]

  private func height(_ view: some View, _ size: DynamicTypeSize) -> CGFloat {
    let host = UIHostingController(
      rootView: view.environment(\.dynamicTypeSize, size).fixedSize(horizontal: false, vertical: true))
    host.safeAreaRegions = []
    return host.sizeThatFits(in: CGSize(width: Self.width, height: 2000)).height
  }

  @Test(arguments: states, [false, true])
  func expandedIslandFits(_ state: AlertActivityState, _ isStale: Bool) {
    let presentation = AlertActivityPresentation(state: state, isStale: isStale)
    for size in DynamicTypeSize.allCases where size <= .xxxLarge {
      let title = height(AlertActivityIslandTitle(presentation: presentation), size)
      let bottom = height(
        AlertActivityIslandBottom(presentation: presentation, attributes: LiveActivityPresentationTests.attributes,
                                  showsAcknowledge: !isStale), size)
      #expect(title > 10 && bottom > 40, "\(size): \(title) and \(bottom) pt cannot be the whole Island")
      #expect(title + bottom + Self.systemSpace <= Self.islandHeight, "\(size): \(title) + \(bottom) pt")
    }
  }
}
