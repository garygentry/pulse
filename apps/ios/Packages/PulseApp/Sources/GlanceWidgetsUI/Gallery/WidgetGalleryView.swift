#if DEBUG
import Foundation
import GlanceCore
import SwiftUI
import WidgetKit

/// Debug-only widget gallery: every gallery state of one family, in one rendering variant. Each cell is the family's
/// real view (the same view the extension renders), fed the state's fixture entry; nothing here draws content of its
/// own. Shown by the Debug app instead of the shell when launched with the widget-gallery flag.
///
/// Identifiers: `gallery.family` / `gallery.variant` (the two selectors), `gallery.family.<raw>` /
/// `gallery.variant.<raw>` (their options), `gallery.root` (the scrolling column) and
/// `gallery.<family>.<state>.<variant>` (one cell).
public struct WidgetGalleryView: View {
  @State private var family: GalleryFamily
  @State private var variant: GalleryVariant

  /// - Parameters:
  ///   - initialFamily: the family selected first.
  ///   - initialVariant: the variant selected first.
  public init(initialFamily: GalleryFamily = .systemSmall, initialVariant: GalleryVariant = .light) {
    _family = State(initialValue: initialFamily)
    _variant = State(initialValue: initialVariant)
  }

  public var body: some View {
    VStack(spacing: 8) {
      // The selectors keep one text size: at accessibility sizes they would fill the screen and hide the cells.
      Group {
        GallerySegments(selection: $family, identifier: "gallery.family")
        GallerySegments(selection: $variant, identifier: "gallery.variant")
      }
      .dynamicTypeSize(.large)
      ScrollView {
        VStack(spacing: 16) {
          ForEach(GalleryState.allCases) { state in
            // The home families get more than a screen each, so with one cell in view its neighbours are off screen. A
            // neighbour hidden under the selectors would still be judged by an audit, against the wrong background.
            // The smaller cells are audited anywhere in the column, not only centred, so they need the larger gap.
            if family.size.height > 150 {
              GalleryCell(family: family, state: state, variant: variant)
                .containerRelativeFrame(.vertical) { height, _ in height * (family.size.height > 300 ? 1.3 : 1.4) }
            } else {
              GalleryCell(family: family, state: state, variant: variant)
            }
          }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
      }
      .accessibilityIdentifier("gallery.root")
    }
  }
}

/// A segmented selector over a gallery enum. Built from buttons, not a segmented `Picker`, so each option carries its
/// own accessibility identifier (a segmented picker drops identifiers set on its options). The options wrap onto
/// several rows, so every option is always on screen.
private struct GallerySegments<Option: RawRepresentable & CaseIterable & Identifiable & Hashable>: View
where Option.RawValue == String, Option.AllCases: RandomAccessCollection {
  @Binding var selection: Option
  let identifier: String

  var body: some View {
    GalleryFlowLayout(spacing: 4) {
      ForEach(Option.allCases) { option in
        let selected = option == selection
        Button {
          selection = option
        } label: {
          Text(verbatim: option.rawValue)
            .font(.footnote)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(selected ? AnyShapeStyle(.tint.opacity(0.25)) : AnyShapeStyle(.fill.quaternary),
                        in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("\(identifier).\(option.rawValue)")
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
    .padding(.horizontal, 12)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier(identifier)
  }
}

/// Lays subviews out left to right, starting a new row when the next one does not fit.
private struct GalleryFlowLayout: Layout {
  let spacing: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let rows = arrange(subviews, width: proposal.width ?? .infinity)
    let width = rows.map(\.width).max() ?? 0
    let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
    return CGSize(width: proposal.width ?? width, height: height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var y = bounds.minY
    for row in arrange(subviews, width: bounds.width) {
      var x = bounds.minX
      for index in row.indices {
        let size = subviews[index].sizeThatFits(.unspecified)
        subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
        x += size.width + spacing
      }
      y += row.height + spacing
    }
  }

  private struct Row {
    var indices: [Int] = []
    var width: CGFloat = 0
    var height: CGFloat = 0
  }

  private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
    var rows: [Row] = []
    var row = Row()
    for index in subviews.indices {
      let size = subviews[index].sizeThatFits(.unspecified)
      let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
      if needed > width, !row.indices.isEmpty {
        rows.append(row)
        row = Row()
      }
      row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
      row.height = max(row.height, size.height)
      row.indices.append(index)
    }
    if !row.indices.isEmpty { rows.append(row) }
    return rows
  }
}

/// One gallery cell: the family's real view for `state`, in a rounded container of the family's size, with the
/// variant's colour scheme and rendering approximation.
private struct GalleryCell: View {
  let family: GalleryFamily
  let state: GalleryState
  let variant: GalleryVariant

  var body: some View {
    let entry = state.entry()
    let size = family.size
    styled(content(entry))
      .frame(width: size.width, height: size.height)
      .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
      .environment(\.colorScheme, variant == .light ? .light : .dark)
      // The cell's own bounds, not those of content that outgrows it.
      .contentShape(.accessibility, Rectangle())
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text(verbatim: label(entry)))
      .accessibilityIdentifier("gallery.\(family.rawValue).\(state.rawValue).\(variant.rawValue)")
  }

  private var cornerRadius: CGFloat {
    switch family {
    case .accessoryCircular: family.size.width / 2
    case .accessoryInline: 6
    case .controlLabel: 16
    default: 22
    }
  }

  /// The real view for the family.
  @ViewBuilder private func content(_ entry: GlanceEntry) -> some View {
    switch family {
    case .systemSmall: HomeWidgetView(entry: entry, family: .systemSmall).padding(16)
    case .systemMedium: HomeWidgetView(entry: entry, family: .systemMedium).padding(16)
    case .systemLarge: HomeWidgetView(entry: entry, family: .systemLarge).padding(16)
    case .accessoryCircular: LockWidgetView(entry: entry, family: .accessoryCircular)
    case .accessoryRectangular: LockWidgetView(entry: entry, family: .accessoryRectangular).padding(4)
    case .accessoryInline: LockWidgetView(entry: entry, family: .accessoryInline).padding(.horizontal, 4)
    case .standBy:
      // The small view at StandBy scale: laid out at the small size, then scaled up to the StandBy size.
      let small = GalleryFamily.systemSmall.size
      HomeWidgetView(entry: entry, family: .systemSmall)
        .padding(16)
        .frame(width: small.width, height: small.height)
        .scaleEffect(family.size.width / small.width)
    case .controlLabel:
      FiringControlLabel(content: FiringControlContent.make(entry: entry))
        .labelStyle(.iconOnly)
        .font(.title2)
    }
  }

  /// The variant's rendering approximation over a system-filled background.
  @ViewBuilder private func styled(_ view: some View) -> some View {
    switch variant {
    case .light, .dark:
      ZStack {
        Rectangle().fill(.fill.tertiary)
        view
      }
    case .tinted:
      // The gallery tint at the content's luminance, on the (dark) background. Not a `luminanceToAlpha` mask: inside a
      // mask, text in the default foreground style came out black, so it was missing.
      ZStack {
        Rectangle().fill(.background)
        view.grayscale(1).colorMultiply(Color(.galleryTint))
      }
    case .standByNight:
      // Monochrome, multiplied by the night red, on the (dark) background.
      ZStack {
        Rectangle().fill(.background)
        view.grayscale(1).colorMultiply(Color(.galleryNightRed))
      }
    }
  }

  private func label(_ entry: GlanceEntry) -> String {
    if family == .controlLabel {
      return String(localized: FiringControlLabel.text(for: FiringControlContent.make(entry: entry)))
    }
    return WidgetAccessibility.label(for: entry)
  }
}
#endif
