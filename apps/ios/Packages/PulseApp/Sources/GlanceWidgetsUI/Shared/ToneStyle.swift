import StatusUI
import SwiftUI
import WidgetKit

/// Applies a tone only in full colour. In accented and vibrant rendering (tinted Home Screen, Lock Screen, StandBy
/// night) the system flattens colour, so meaning comes from symbol and text alone and the content uses `.primary`.
struct ToneStyle: ViewModifier {
  let tone: Tone
  @Environment(\.widgetRenderingMode) private var mode

  func body(content: Content) -> some View {
    if mode == .fullColor {
      content.foregroundStyle(tone.foreground)
    } else {
      content.foregroundStyle(.primary)
    }
  }
}

extension View {
  /// `ToneStyle(tone:)`.
  func toneStyle(_ tone: Tone) -> some View { modifier(ToneStyle(tone: tone)) }
}
