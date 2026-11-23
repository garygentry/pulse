import AppShell
import Foundation
import MonitoringCore
import Observation
import PulseKit
import SwiftUI

/// Posts polite announcements for two changes on the screen on view: the firing count and the worst status shown.
///
/// A section root holds one in `@State`, sets `isOnScreen` from onAppear / onDisappear and calls `observe(_:)` with
/// each applied value. The text holds counts and status labels only, never alert or target names.
///
/// `Observable` is conformed by hand: the `@Observable` macro expands to `Observation.ObservationRegistrar`, which the
/// nested `Observation` type would shadow.
@MainActor
final class LiveAnnouncer: Observable {
  /// The worst status a screen shows.
  enum Worst: Equatable, Sendable {
    /// Overview, Estate, Timeline: an estate or lane status.
    case target(TargetStatus)
    /// Alerts: the worst firing severity; `nil` when nothing fires.
    case severity(SeverityKey?)
  }

  /// One observation.
  struct Observation: Equatable, Sendable {
    let firingCount: Int?
    let worst: Worst?

    init(firingCount: Int?, worst: Worst?) {
      self.firingCount = firingCount
      self.worst = worst
    }
  }

  /// What to say.
  enum Announcement: Equatable, Sendable {
    case newFiring(Int)
    case fewerFiring(Int)
    case worstChanged(Worst)
  }

  /// The section whose root owns this announcer.
  let section: AppSection
  /// Set by the root's onAppear / onDisappear (a pushed detail makes the root disappear).
  var isOnScreen: Bool {
    get {
      registrar.access(self, keyPath: \.isOnScreen)
      return onScreen
    }
    set {
      registrar.withMutation(of: self, keyPath: \.isOnScreen) { onScreen = newValue }
    }
  }

  private let registrar = ObservationRegistrar()
  private var onScreen = false
  private let post: @MainActor (AttributedString) -> Void
  private var previous: Observation?

  init(section: AppSection, post: @escaping @MainActor (AttributedString) -> Void = LiveAnnouncer.postPolite) {
    self.section = section
    self.post = post
  }

  /// Diffs against the previous observation and posts if `isOnScreen`. The first observation is the baseline and
  /// posts nothing. Observations while off screen update the baseline silently.
  func observe(_ observation: Observation) {
    defer { previous = observation }
    guard let previous, onScreen else { return }
    for announcement in Self.diff(previous, observation) {
      post(AttributedString(localized: Self.text(announcement)))
    }
  }

  /// The pure diff: count change first, then worst change. A `nil` on either side of a field is no change, and a
  /// change to "nothing fires" (`.severity(nil)`) is left to the count announcement.
  static func diff(_ old: Observation, _ new: Observation) -> [Announcement] {
    var result: [Announcement] = []
    if let before = old.firingCount, let after = new.firingCount {
      if after > before {
        result.append(.newFiring(after - before))
      } else if after < before {
        result.append(.fewerFiring(before - after))
      }
    }
    if let before = old.worst, let after = new.worst, before != after, after != .severity(nil) {
      result.append(.worstChanged(after))
    }
    return result
  }

  /// The announcement text. Status words are the shell's status-table labels.
  static func text(_ announcement: Announcement) -> LocalizedStringResource {
    switch announcement {
    case .newFiring(let count):
      return MonitoringStrings.firingNew(count)
    case .fewerFiring(let count):
      return MonitoringStrings.firingFewer(count)
    case .worstChanged(.target(let status)):
      let label = StatusTables.targetStatus(.known(status)).label
      return MonitoringStrings.worstStatus(String(localized: label))
    case .worstChanged(.severity(let key)):
      let label = StatusTables.alertSeverity((key ?? .unknown).rawValue).label
      return MonitoringStrings.worstSeverity(String(localized: label))
    }
  }

  /// Posts `text` as a low-priority (polite) VoiceOver announcement.
  static func postPolite(_ text: AttributedString) {
    var polite = text
    polite.accessibilitySpeechAnnouncementPriority = .low
    AccessibilityNotification.Announcement(polite).post()
  }
}
