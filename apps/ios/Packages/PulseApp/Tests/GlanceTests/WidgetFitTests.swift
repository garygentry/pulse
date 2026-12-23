import GlanceCore
import StatusUI
import SwiftUI
import Testing
import UIKit
import WidgetKit
@testable import GlanceWidgetsUI

/// A widget cannot grow or scroll, so its content must fit the family's height at every text size.
/// Protects: every home family and gallery state, at all 12 Dynamic Type sizes; that small and medium really grow above
/// the default size and never drop the count, the badge or the data's age. Not covered: widths of alert rows (long names
/// may truncate) and the accessory families, whose text size WidgetKit limits itself.
@MainActor
@Suite("Home widgets fit their height at every text size")
struct WidgetFitTests {
  /// The height `view` needs at `width`. Fixing the vertical size asks for the ideal height, not the proposed one.
  private func idealHeight(_ view: some View, width: CGFloat) -> CGFloat {
    let host = UIHostingController(rootView: view.fixedSize(horizontal: false, vertical: true))
    host.safeAreaRegions = []
    return host.sizeThatFits(in: CGSize(width: width, height: 2000)).height
  }

  nonisolated private static let families: [GalleryFamily] = [.systemSmall, .systemMedium, .systemLarge]

  private static func widgetFamily(_ family: GalleryFamily) -> WidgetFamily {
    switch family {
    case .systemSmall: .systemSmall
    case .systemMedium: .systemMedium
    default: .systemLarge
    }
  }

  /// The gallery pads home families by 16 points, like the system's content margins.
  nonisolated private static func room(_ family: GalleryFamily) -> CGSize {
    CGSize(width: family.size.width - 32, height: family.size.height - 32)
  }

  @Test(arguments: families, GalleryState.allCases)
  func contentFits(_ family: GalleryFamily, _ state: GalleryState) async {
    let room = Self.room(family)
    for size in DynamicTypeSize.allCases {
      await Task.yield()  // Rendering holds the main actor, which clock-driven suites running in parallel need.
      let view = HomeWidgetView(entry: state.entry(), family: Self.widgetFamily(family))
        .environment(\.dynamicTypeSize, size)
      let height = idealHeight(view, width: room.width)
      #expect(height > 20, "\(size): \(height) pt cannot be the whole widget")
      #expect(height <= room.height, "\(size): \(height) pt in \(room.height) pt")
    }
  }

  // MARK: Growth above the default size

  /// The widget's pixels at `size`.
  private func pixels(_ view: some View, _ size: DynamicTypeSize, in room: CGSize) throws -> Data {
    let content = view.environment(\.dynamicTypeSize, size).frame(width: room.width, height: room.height)
      .background(Color.white)
    return try #require(ImageRenderer(content: content).uiImage?.pngData())
  }

  @Test("Small and medium grow above the default size, up to their cap",
        arguments: [GalleryFamily.systemSmall, .systemMedium])
  func growsAboveTheDefault(_ family: GalleryFamily) throws {
    let widget = Self.widgetFamily(family)
    #expect(WidgetTextCap.size(for: widget) == .accessibility1)
    let view = HomeWidgetView(entry: GalleryState.currentAllClear.entry(), family: widget)
    let sizes: [DynamicTypeSize] = [.large, .xLarge, .xxLarge, .xxxLarge, .accessibility1]
    let images = try sizes.map { try pixels(view, $0, in: Self.room(family)) }
    #expect(Set(images).count == sizes.count, "two sizes draw the same widget")
    #expect(try pixels(view, .accessibility5, in: Self.room(family)) == images.last, "the cap is not applied")
  }

  @Test("The accessory families draw at the default size at most",
        arguments: [GalleryFamily.accessoryCircular, .accessoryRectangular, .accessoryInline])
  func accessoriesStopAtTheDefault(_ family: GalleryFamily) throws {
    let widget: WidgetFamily = switch family {
    case .accessoryCircular: .accessoryCircular
    case .accessoryRectangular: .accessoryRectangular
    default: .accessoryInline
    }
    #expect(WidgetTextCap.size(for: widget) == .large)
    let view = LockWidgetView(entry: GalleryState.currentFiring.entry(), family: widget)
    let atDefault = try pixels(view, .large, in: family.size)
    #expect(try pixels(view, .xSmall, in: family.size) != atDefault, "the text size is not followed at all")
    for size in DynamicTypeSize.allCases where size > .large {
      #expect(try pixels(view, size, in: family.size) == atDefault, "\(size) draws larger")
    }
  }

  /// "Unreachable" once broke as "Unreach-able" in medium's summary column.
  @Test("A badge of one word stays on one line in the narrowest summary", arguments: GalleryState.allCases)
  func oneWordBadgeIsOneLine(_ state: GalleryState) {
    let entry = state.entry()
    let label = String(localized: WidgetStatePresentation.badge(for: entry.state, now: entry.date).label)
    guard !label.contains(" ") else { return }
    let badge = WidgetStateBadge(state: entry.state, now: entry.date).environment(\.dynamicTypeSize, .large)
    let width = Self.summaryWidths.min() ?? 0
    #expect(idealHeight(badge, width: width) <= idealHeight(badge, width: 1000) + 0.5, "\(label) breaks")
    if label == "Unreachable" {
      let plain = StatusLabel(WidgetStatePresentation.badge(for: entry.state, now: entry.date))
        .environment(\.dynamicTypeSize, .large)
      #expect(idealHeight(plain, width: width) > idealHeight(plain, width: 1000) + 5, "the check cannot fail")
    }
  }

  /// The width of the summary: the whole small widget, or medium's first column.
  nonisolated private static let summaryWidths: [CGFloat] = [room(.systemSmall).width, room(.systemMedium).width * 0.4]

  private func summary(_ state: WidgetState) -> some View {
    WidgetSummary(content: WidgetContent(GlanceEntry(date: GalleryFixtures.now, state: state,
                                                     server: GalleryFixtures.serverKey,
                                                     nickname: GalleryFixtures.serverName, isPinnedElsewhere: false)))
      .widgetTextCap(.systemSmall)
  }

  /// Each of the three is changed on its own; if the size did not draw it, the pixels would stay the same.
  @Test("The count, the badge and the data's age are drawn at every size", arguments: summaryWidths)
  func essentialsAreAlwaysDrawn(_ width: CGFloat) async throws {
    typealias F = GalleryFixtures
    let room = CGSize(width: width, height: Self.room(.systemSmall).height)
    for size in DynamicTypeSize.allCases {
      await Task.yield()  // Rendering holds the main actor, which clock-driven suites running in parallel need.
      let base = try pixels(summary(.stale(F.snapshot(alerts: 3, fetchedAgo: 2700))), size, in: room)
      let count = try pixels(summary(.stale(F.snapshot(alerts: 4, fetchedAgo: 2700))), size, in: room)
      let age = try pixels(summary(.stale(F.snapshot(alerts: 3, fetchedAgo: 3300))), size, in: room)
      let badge = try pixels(summary(.unreachable(last: F.snapshot(alerts: 3, fetchedAgo: 2700, error: .unreachable))),
                             size, in: room)
      #expect(base != count, "\(size): no count")
      #expect(base != age, "\(size): no data age")
      #expect(base != badge, "\(size): no badge")
    }
  }

  @Test("Every badge under a count fits one line without being cut off, at the largest size")
  func compactLabelsFit() {
    typealias F = GalleryFixtures
    let errors: [GlanceFetchError] = [.unreachable, .timeout, .certificate, .nonPulse, .server]
    let states: [WidgetState] = errors.map { .unreachable(last: F.snapshot(alerts: 3, error: $0)) } + [
      .alertDataNotCurrent(F.snapshot(alerts: 3, alertsOK: false), lastGood: .at(F.now)),
      .alertDataNotCurrent(F.snapshot(alerts: 3, alertsOK: false), lastGood: .never),
      .stale(F.snapshot(alerts: 3)), .current(F.snapshot(alerts: 0)), .current(F.snapshot(alerts: 250)),
    ]
    let narrowest = Self.summaryWidths.min() ?? 0
    for state in states {
      let label = WidgetStatePresentation.compactLabel(for: state, now: F.now)
      let text = Text(label).font(.subheadline.weight(.semibold)).environment(\.dynamicTypeSize, .accessibility1)
      let host = UIHostingController(rootView: text.fixedSize())
      // The badge may shrink to 0.6; the symbol and its spacing take about 28 points.
      let width = host.sizeThatFits(in: CGSize(width: 2000, height: 2000)).width * 0.6
      #expect(width <= narrowest - 28, "\(String(localized: label)): \(width) pt")
    }
  }

  @Test("At large text an earlier day's \"as of\" is the short date only")
  func compactAsOf() throws {
    let now = GalleryFixtures.now
    let earlier = now.addingTimeInterval(-3 * 86_400)
    let compact = try #require(AsOfLabel.time(fetchedAt: earlier, now: now, isCompact: true))
    let full = try #require(AsOfLabel.time(fetchedAt: earlier, now: now))
    #expect(compact == earlier.formatted(.dateTime.month(.abbreviated).day()))
    #expect(compact.count < full.count)
    #expect(AsOfLabel.time(fetchedAt: now, now: now, isCompact: true) == AsOfLabel.time(fetchedAt: now, now: now))
  }
}
