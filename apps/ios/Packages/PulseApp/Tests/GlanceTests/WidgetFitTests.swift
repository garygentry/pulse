import SwiftUI
import Testing
import UIKit
import WidgetKit
@testable import GlanceWidgetsUI

/// A widget cannot grow or scroll, so its content must fit the family's height at every text size.
/// Protects: every home family and gallery state, at all 12 Dynamic Type sizes. Not covered: widths (long names may
/// truncate) and the accessory families, whose text size WidgetKit limits itself.
@MainActor
@Suite("Home widgets fit their height at every text size")
struct WidgetFitTests {
  /// The height `view` needs at `width`. Fixing the vertical size asks for the ideal height, not the proposed one.
  private func idealHeight(_ view: some View, width: CGFloat) -> CGFloat {
    let host = UIHostingController(rootView: view.fixedSize(horizontal: false, vertical: true))
    host.safeAreaRegions = []
    return host.sizeThatFits(in: CGSize(width: width, height: 2000)).height
  }

  @Test(arguments: [GalleryFamily.systemSmall, .systemLarge], GalleryState.allCases)
  func contentFits(_ family: GalleryFamily, _ state: GalleryState) {
    // The gallery pads home families by 16 points, like the system's content margins.
    let room = CGSize(width: family.size.width - 32, height: family.size.height - 32)
    let widget: WidgetFamily = family == .systemSmall ? .systemSmall : .systemLarge
    for size in DynamicTypeSize.allCases {
      let view = HomeWidgetView(entry: state.entry(), family: widget)
        .environment(\.dynamicTypeSize, size)
      let height = idealHeight(view, width: room.width)
      #expect(height <= room.height, "\(size): \(height) pt in \(room.height) pt")
    }
  }

  @Test("Medium alert rows fit beside the summary at every text size", arguments: DynamicTypeSize.allCases)
  func mediumRowsFit(_ size: DynamicTypeSize) {
    let family = GalleryFamily.systemMedium.size
    let rows = WidgetAlertRows(content: WidgetContent(GalleryState.currentOverflow.entry()), family: .systemMedium)
      .widgetTextCap(.systemMedium)
      .environment(\.dynamicTypeSize, size)
    let height = idealHeight(rows, width: (family.width - 32) * 0.6 - 12)
    #expect(height <= family.height - 32, "\(height) pt")
  }
}
