import SwiftUI

/// A status as symbol + text, never colour alone, mirroring the web's `StatusBadge` variants:
/// `.soft` is a tinted pill with a border, `.outline` a border without fill, `.dot` a tinted symbol beside plain text.
///
/// VoiceOver reads the label text only. The symbol is hidden, so a tone is announced as its text.
public struct StatusLabel: View {
  private let presentation: StatusPresentation
  @ScaledMetric(relativeTo: .subheadline) private var horizontalPadding: CGFloat = 8
  @ScaledMetric(relativeTo: .subheadline) private var verticalPadding: CGFloat = 3
  @ScaledMetric(relativeTo: .subheadline) private var spacing: CGFloat = 4

  /// - Parameter presentation: from `StatusTables`, `ConnectionState.presentation` or a feature's own table.
  public init(_ presentation: StatusPresentation) { self.presentation = presentation }

  public var body: some View {
    let tone = presentation.tone
    HStack(alignment: .firstTextBaseline, spacing: spacing) {
      Image(systemName: presentation.symbol)
        .imageScale(.small)
        .foregroundStyle(tone.foreground)
        .accessibilityHidden(true)
      Text(presentation.label)
        .foregroundStyle(presentation.variant == .dot ? Color.primary : tone.foreground)
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }
    .font(.subheadline.weight(.medium))
    .modifier(StatusLabelChrome(tone: tone, variant: presentation.variant,
                                horizontalPadding: horizontalPadding, verticalPadding: verticalPadding))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(presentation.label))
  }
}

/// Variant shape and fill. Internal.
struct StatusLabelChrome: ViewModifier {
  let tone: Tone
  let variant: StatusVariant
  let horizontalPadding: CGFloat
  let verticalPadding: CGFloat
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  /// A capsule at standard sizes. A rounded rectangle at accessibility sizes, where the text may wrap.
  private var shape: AnyShape {
    dynamicTypeSize.isAccessibilitySize
      ? AnyShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
      : AnyShape(Capsule())
  }

  func body(content: Content) -> some View {
    switch variant {
    case .dot:
      content
    case .soft:
      content
        .padding(.horizontal, horizontalPadding).padding(.vertical, verticalPadding)
        .background(tone.background, in: shape)
        .overlay(shape.stroke(tone.border, lineWidth: 1))
    case .outline:
      content
        .padding(.horizontal, horizontalPadding).padding(.vertical, verticalPadding)
        .overlay(shape.stroke(tone.border, lineWidth: 1))
    }
  }
}
