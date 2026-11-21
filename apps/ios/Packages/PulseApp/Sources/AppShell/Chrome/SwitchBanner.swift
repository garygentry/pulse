import SwiftUI

/// The transient "Switched to <nickname>" capsule, shown above the tab content after a link or the switcher changed
/// the active server. The router announces it to VoiceOver and clears it after a few seconds.
struct SwitchBanner: View {
  let nickname: String
  @ScaledMetric(relativeTo: .subheadline) private var horizontalPadding: CGFloat = 14
  @ScaledMetric(relativeTo: .subheadline) private var verticalPadding: CGFloat = 8

  var body: some View {
    let tone = Tone.info
    Label {
      Text(ShellStrings.bannerSwitched(nickname: nickname))
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    } icon: {
      Image(systemName: "arrow.left.arrow.right")
        .accessibilityHidden(true)
    }
    .font(.subheadline.weight(.medium))
    .foregroundStyle(tone.foreground)
    .padding(.horizontal, horizontalPadding)
    .padding(.vertical, verticalPadding)
    .background(tone.background, in: Capsule())
    .overlay(Capsule().strokeBorder(tone.border, lineWidth: 1))
    .padding(.horizontal)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isStaticText)
    .accessibilityIdentifier("switch.banner")
  }
}
