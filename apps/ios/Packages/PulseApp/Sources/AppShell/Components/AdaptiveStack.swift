import SwiftUI

/// A horizontal stack that becomes vertical at accessibility text sizes, or whenever the horizontal layout does not
/// fit. Use it for label/value pairs and for banner text beside a button.
public struct AdaptiveStack<Content: View>: View {
  private let horizontalAlignment: HorizontalAlignment
  private let verticalAlignment: VerticalAlignment
  private let spacing: CGFloat?
  private let content: Content
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  /// - Parameters:
  ///   - horizontalAlignment: alignment of the vertical form. Default `.leading`.
  ///   - verticalAlignment: alignment of the horizontal form. Default `.firstTextBaseline`.
  ///   - spacing: spacing in both forms; `nil` uses the system default.
  public init(horizontalAlignment: HorizontalAlignment = .leading,
              verticalAlignment: VerticalAlignment = .firstTextBaseline,
              spacing: CGFloat? = nil,
              @ViewBuilder content: () -> Content) {
    self.horizontalAlignment = horizontalAlignment
    self.verticalAlignment = verticalAlignment
    self.spacing = spacing
    self.content = content()
  }

  public var body: some View {
    if dynamicTypeSize.isAccessibilitySize {
      vertical
    } else {
      ViewThatFits(in: .horizontal) { horizontal; vertical }
    }
  }

  private var horizontal: some View { HStack(alignment: verticalAlignment, spacing: spacing) { content } }
  private var vertical: some View { VStack(alignment: horizontalAlignment, spacing: spacing) { content } }
}
