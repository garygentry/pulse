import AppShell
import Foundation
import MonitoringCore
import PulseKit
import SwiftUI

/// The Timeline's history loaders and which of them are on screen. Pause stops every loader; resume restarts only the
/// ones whose lane or section is on screen, so a lane that scrolled in while paused keeps its last data.
@MainActor
final class TimelineLoaders {
  private let session: MonitoringSession
  /// Every loader the Timeline asked for, by `ChartSpec.id`.
  private(set) var loaders: [String: HistoryLoader] = [:]
  /// Loaders whose view is on screen.
  private(set) var onScreen: Set<String> = []
  /// Loaders this screen has called `appear()` on and not yet `disappear()`.
  private(set) var appeared: Set<String> = []

  init(session: MonitoringSession) {
    self.session = session
  }

  /// `true` while the Timeline window is paused.
  var isPaused: Bool { session.timelinePausedAt != nil }

  /// The timeline-scope loader for `spec`, created on first request and cached by the session.
  func loader(_ spec: ChartSpec) -> HistoryLoader {
    if let loader = loaders[spec.id] { return loader }
    let loader = session.history(spec, scope: .timeline)
    loaders[spec.id] = loader
    return loader
  }

  /// The loader for `spec` when this screen has already asked for it; never creates one.
  func existing(_ spec: ChartSpec) -> HistoryLoader? { loaders[spec.id] }

  /// `spec`'s view came on screen: fetch and refresh it, unless paused.
  @discardableResult
  func show(_ spec: ChartSpec) -> HistoryLoader {
    let loader = loader(spec)
    onScreen.insert(spec.id)
    if !isPaused, appeared.insert(spec.id).inserted { loader.appear() }
    return loader
  }

  /// `spec`'s view left the screen.
  func hide(_ spec: ChartSpec) {
    onScreen.remove(spec.id)
    guard appeared.remove(spec.id) != nil else { return }
    loaders[spec.id]?.disappear()
  }

  /// Pause: `disappear()` on every Timeline loader (requests and timers stop, data is kept).
  func pause() {
    for key in appeared { loaders[key]?.disappear() }
    appeared.removeAll()
  }

  /// Resume: `appear()` on the loaders that are on screen, which fetches once and restarts their refresh.
  func resume() {
    for key in onScreen.sorted() where appeared.insert(key).inserted { loaders[key]?.appear() }
  }

  /// The Timeline left the screen: every loader disappears.
  func leave() {
    pause()
    onScreen.removeAll()
  }

  /// Pull to refresh: refetch every on-screen loader, unless paused.
  func refreshOnScreen() {
    guard !isPaused else { return }
    for key in appeared.sorted() { loaders[key]?.refresh() }
  }
}

/// The toolbar's pause and resume actions, outside the view so tests can drive them.
@MainActor
enum TimelineActions {
  /// Freezes the window at now, stops every Timeline loader and announces it.
  static func pause(session: MonitoringSession, loaders: TimelineLoaders,
                    announce: (AttributedString) -> Void = { LiveAnnouncer.postPolite($0) }) {
    guard session.timelinePausedAt == nil else { return }
    session.timelinePausedAt = session.wallClock()
    loaders.pause()
    announce(AttributedString(localized: MonitoringStrings.timelinePausedAnnouncement))
  }

  /// Follows now again, restarts the on-screen loaders and announces it.
  static func resume(session: MonitoringSession, loaders: TimelineLoaders,
                     announce: (AttributedString) -> Void = { LiveAnnouncer.postPolite($0) }) {
    guard session.timelinePausedAt != nil else { return }
    session.timelinePausedAt = nil
    loaders.resume()
    announce(AttributedString(localized: MonitoringStrings.timelineResumedAnnouncement))
  }

  /// The ranges the toolbar offers: the alert history's ranges in contract order, plus the current range so the
  /// picker always has its selection.
  static func offeredRanges(timeline: TimelinePayload?, current: RangeID) -> [RangeID] {
    let offered = Set(HistoryRanges.offered(for: .alerts, timeline: timeline))
    return RangeID.allCases.filter { offered.contains($0) || $0 == current }
  }
}

/// The pinned Timeline toolbar: range picker, live state, pause toggle, the out-of-history notice and the estate
/// time zone.
struct TimelineToolbar: View {
  @Bindable var session: MonitoringSession
  let onPause: () -> Void
  let onResume: () -> Void
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    let clock = session.clock
    VStack(alignment: .leading, spacing: 6) {
      Picker(selection: $session.timelineRange) {
        ForEach(TimelineActions.offeredRanges(timeline: session.timeline.value, current: session.timelineRange),
                id: \.self) { range in
          Text(MonitoringStrings.chartRange(range))
            .accessibilityLabel(Text(MonitoringStrings.chartRangeSpoken(range)))
            .tag(range)
        }
      } label: {
        Text(MonitoringStrings.timelineRangeLabel)
      }
      .adaptivePickerStyle(accessibilitySize: dynamicTypeSize.isAccessibilitySize)
      .accessibilityIdentifier("timeline.range")

      AdaptiveStack {
        liveState(clock)
        Spacer(minLength: 0)
        pauseToggle
      }

      TimelineView(.periodic(from: .now, by: 60)) { context in
        let window = TimelineWindow(range: session.timelineRange, end: session.timelinePausedAt)
        if window.outsideHistory(now: context.date) {
          StatusLabel(StatusPresentation(tone: .info, label: MonitoringStrings.pausedWindowOutOfHistory(
            range: String(localized: MonitoringStrings.chartRange(session.timelineRange))), symbol: "info.circle"))
            .accessibilityIdentifier("timeline.outOfHistory")
        }
      }

      Text(MonitoringStrings.timelineTimesIn(clock.zoneIdentifier))
        .font(.footnote)
        .foregroundStyle(Tone.supportingText)
      if clock.showsFallbackMarker {
        Text(MonitoringStrings.tzFallbackMarker)
          .font(.footnote)
          .foregroundStyle(Tone.supportingText)
          .accessibilityIdentifier("timeline.tzFallback")
      }
    }
    .padding(.horizontal)
    .padding(.vertical, 8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.background)
  }

  @ViewBuilder
  private func liveState(_ clock: EstateClock) -> some View {
    let paused = session.timelinePausedAt
    Label {
      if let paused {
        Text(MonitoringStrings.timelineShowingUntil(clock.format(paused)))
      } else {
        Text(MonitoringStrings.timelineLive)
      }
    } icon: {
      Image(systemName: paused == nil ? "dot.radiowaves.left.and.right" : "clock")
    }
    .font(.subheadline)
    .accessibilityElement(children: .combine)
    .accessibilityValue(Text(paused == nil ? MonitoringStrings.timelineStateValueLive
                                           : MonitoringStrings.timelineStateValuePaused))
    .accessibilityIdentifier("timeline.liveState")
  }

  @ViewBuilder
  private var pauseToggle: some View {
    let paused = session.timelinePausedAt != nil
    Button {
      if paused { onResume() } else { onPause() }
    } label: {
      Text(paused ? MonitoringStrings.timelineResume : MonitoringStrings.timelinePause)
    }
    .buttonStyle(.bordered)
    .overlay {
      if paused {
        Capsule().strokeBorder(StatusTables.targetStatus(.known(.warning)).tone.border, lineWidth: 1)
      }
    }
    .accessibilityIdentifier("timeline.pauseToggle")
  }
}
