import Foundation
import GlanceCore

/// What the Control Center firing control shows and where a tap goes. Built from the widget cache only: the control
/// never fetches, so it is as fresh as the last app or widget refresh.
public struct FiringControlContent: Sendable, Equatable {
  /// The count to show (current, stale or unavailable).
  public let value: FiringControlValue
  /// False when no server is saved: the control then offers set-up instead of a count.
  public let isSetUp: Bool
  /// The tap target: the active server's Firing tab, or onboarding when not set up.
  public let url: URL

  /// Memberwise.
  public init(value: FiringControlValue, isSetUp: Bool, url: URL) {
    self.value = value
    self.isSetUp = isSetUp
    self.url = url
  }

  /// The content for the active server, read from the cache through `engine.snapshot` (never fetches, writes or
  /// records).
  public static func make(engine: GlanceTimelineEngine, now: Date) async -> FiringControlContent {
    make(entry: await engine.snapshot(selection: .active, now: now))
  }

  /// The content for one widget entry: 06's `FiringControlValue.make` for the value, onboarding when not set up.
  static func make(entry: GlanceEntry) -> FiringControlContent {
    if case .notSetUp = entry.state {
      return FiringControlContent(value: .unavailable, isSetUp: false, url: onboardingURL)
    }
    let url = entry.server.flatMap { GlanceRoute.firing(server: $0).url }
      ?? GlanceRoute.settings.url ?? onboardingURL
    return FiringControlContent(value: FiringControlValue.make(entry.state), isSetUp: true, url: url)
  }

  /// A fixed value for the controls gallery: no count yet. Performs no I/O.
  public static let preview = FiringControlContent(value: .unavailable, isSetUp: true, url: onboardingURL)

  /// The onboarding link. `GlanceRoute.onboarding` is a fixed literal, so the fallback is never used.
  static let onboardingURL: URL = GlanceRoute.onboarding.url ?? URL(filePath: "/")
}
