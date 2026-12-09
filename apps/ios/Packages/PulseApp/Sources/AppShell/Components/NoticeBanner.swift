import SwiftUI

/// One notice as a full-width banner. It shows the tone's symbol, the title, the message and a Dismiss button, so the
/// status never depends on colour alone. Tone colours resolve per appearance from `Tone.xcassets`. The layout stacks
/// vertically at accessibility sizes. There, once the host gives a window height, the title and message scroll inside
/// a bounded area so a long message can never move the Dismiss button or the tab bar off screen.
public struct NoticeBanner: View {
  private let notice: Notice
  private let onDismiss: @MainActor () -> Void
  /// The height of the window the banner is shown in, set by `NoticeHost`. `nil` leaves the text unbounded.
  private var windowHeight: CGFloat?
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @ScaledMetric(relativeTo: .body) private var scaledPadding: CGFloat = 12
  @ScaledMetric(relativeTo: .body) private var scaledDismissTarget: CGFloat = 44
  /// Spacing grows with the text but stops at 20 pt, so the bounded banner spends its height on words.
  private var padding: CGFloat { min(scaledPadding, 20) }
  /// At least 44 pt, growing with the text up to 64 pt.
  private var dismissTarget: CGFloat { min(max(scaledDismissTarget, 44), 64) }

  /// - Parameters:
  ///   - notice: what to show.
  ///   - onDismiss: called when the operator taps Dismiss. `NoticeHost` passes `NoticeCenter.dismiss(id:)`.
  public init(notice: Notice, onDismiss: @escaping @MainActor () -> Void) {
    self.notice = notice
    self.onDismiss = onDismiss
  }

  /// The same banner, with its text bounded for a window `height` points tall. Internal: `NoticeHost` sets it.
  func window(height: CGFloat?) -> NoticeBanner {
    var copy = self
    copy.windowHeight = height
    return copy
  }

  /// The most the title and message may take at `isAccessibilitySize` in a window `windowHeight` points tall, or
  /// `nil` for no bound. A quarter of the window, so with the Dismiss row below it the banner stays near a third.
  static func textHeightCap(windowHeight: CGFloat?, isAccessibilitySize: Bool) -> CGFloat? {
    guard isAccessibilitySize, let windowHeight, windowHeight > 0 else { return nil }
    return (windowHeight / 4).rounded(.down)
  }

  public var body: some View {
    let tone = notice.tone
    AdaptiveStack(verticalAlignment: .center, spacing: padding) {
      boundedText(tone)
      Button(action: onDismiss) {
        Image(systemName: "xmark")
          .font(.body.weight(.semibold))
          .frame(minWidth: dismissTarget, minHeight: dismissTarget)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .foregroundStyle(tone.foreground)
      .accessibilityLabel(Text(ShellStrings.noticeDismiss))
      .accessibilityHint(Text(ShellStrings.noticeDismissHint))
      .accessibilityIdentifier("notice.dismiss")
    }
    .padding(.horizontal, padding)
    .padding(.vertical, padding / 2)
    .background(tone.background)
    .overlay(alignment: .bottom) { Rectangle().fill(tone.border).frame(height: 1) }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("notice.banner")
  }

  /// The text, scrolling inside the cap when it would not fit (accessibility sizes only). The Dismiss button stays
  /// outside the scrolling area.
  @ViewBuilder private func boundedText(_ tone: Tone) -> some View {
    if let cap = Self.textHeightCap(windowHeight: windowHeight,
                                    isAccessibilitySize: dynamicTypeSize.isAccessibilitySize) {
      ViewThatFits(in: .vertical) {
        text(tone)
        ScrollView(.vertical) { text(tone) }
          .scrollBounceBehavior(.basedOnSize)
          .scrollIndicators(.visible)
      }
      .frame(maxHeight: cap)
    } else {
      text(tone)
    }
  }

  private func text(_ tone: Tone) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: padding / 2) {
      Image(systemName: Self.symbol(for: tone))
        .foregroundStyle(tone.foreground)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(notice.title).font(.subheadline.weight(.semibold)).foregroundStyle(tone.foreground)
        Text(notice.message).font(.footnote).foregroundStyle(.primary)
      }
      .fixedSize(horizontal: false, vertical: true)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
    // The tone is part of the identifier so UI tests can check it without reading colours.
    .accessibilityIdentifier("notice.banner.\(tone.rawValue)")
  }

  /// One symbol per tone, taken from the pinned icon vocabulary (`LucideIcon`). Internal.
  static func symbol(for tone: Tone) -> String {
    switch tone {
    case .ok: LucideIcon.circleCheck.sfSymbol
    case .warn: LucideIcon.triangleAlert.sfSymbol
    case .danger: LucideIcon.octagonAlert.sfSymbol
    case .info: LucideIcon.info.sfSymbol
    case .pending: LucideIcon.clock.sfSymbol
    case .neutral: LucideIcon.circleAlert.sfSymbol
    }
  }
}

/// Shows `center.current`, announces it, and runs its auto-dismiss timer. With no notice it is a zero-height stack.
struct NoticeHost: View {
  let center: NoticeCenter
  /// The window height the banner's text is bounded against at accessibility sizes; `nil` until measured.
  var windowHeight: CGFloat? = nil
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
  @Environment(\.accessibilitySwitchControlEnabled) private var switchControl

  var body: some View {
    VStack(spacing: 0) {
      if let notice = center.current {
        NoticeBanner(notice: notice) { center.dismiss(id: notice.id) }
          .window(height: windowHeight)
          .id(notice.id)
          .transition(.opacity)
          .onAppear { NoticeAnnouncer.announce(notice) }
      }
    }
    .animation(.default, value: center.current?.id)
    .task(id: center.current?.id) {
      guard let notice = center.current,
            let delay = NoticeCenter.autoDismissDelay(for: notice,
                                                      assistiveTechnologyRunning: voiceOver || switchControl)
      else { return }
      do { try await Task.sleep(for: delay) } catch { return }  // cancelled: the shown notice changed
      if center.current?.id == notice.id { center.dismiss(id: notice.id) }
    }
  }
}

/// Announces a newly shown notice. Warn and danger notices use high priority.
enum NoticeAnnouncer {
  @MainActor static func announce(_ notice: Notice) {
    var text = AttributedString(String(localized: ShellStrings.noticeAnnouncement(
      title: String(localized: notice.title), message: String(localized: notice.message))))
    text.accessibilitySpeechAnnouncementPriority = Notice.persistentTones.contains(notice.tone) ? .high : .default
    AccessibilityNotification.Announcement(text).post()
  }
}
