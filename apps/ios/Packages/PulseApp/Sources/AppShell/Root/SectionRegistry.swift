import OSLog
import SwiftUI

/// Maps each `AppSection` to its root view. Filled once by the composition root, before the first frame.
///
/// Concurrency: `@MainActor`; registration and lookup happen on the main actor only.
@MainActor
public final class SectionRegistry {
  /// One registered section.
  private struct Entry {
    let root: @MainActor () -> AnyView
    /// `nil` for sections registered without a badge.
    let badge: (@MainActor () -> Int?)?
  }

  private var entries: [AppSection: Entry] = [:]
  private let onProgrammerError: @MainActor (String) -> Void

  /// Creates an empty registry.
  public convenience init() {
    self.init(onProgrammerError: SectionRegistry.trap)
  }

  /// Test seam: `onProgrammerError` replaces the Debug trap.
  init(onProgrammerError: @escaping @MainActor (String) -> Void) {
    self.onProgrammerError = onProgrammerError
  }

  /// Registers `root` as `section`'s root view.
  ///
  /// Registering a section twice is a programmer error: it traps in Debug (`assertionFailure`) and, in Release, the
  /// first registration wins and a `.fault` is logged.
  public func register<Content: View>(_ section: AppSection,
                                      @ViewBuilder root: @escaping @MainActor () -> Content) {
    insert(section, root: { AnyView(root()) }, badge: nil)
  }

  /// Registers `root` with a badge source. The tab shows `.badge(n)` when `badge()` returns a positive `n`, and no
  /// badge for `nil`, 0 or a negative value. `badge` is called while the tab bar's body is evaluated, so any
  /// `@Observable` state it reads is tracked and the badge updates live. It must not cache.
  ///
  /// A duplicate registration is a programmer error. It traps in Debug, and in Release the first registration (root
  /// **and** badge) wins and a `.fault` is logged, exactly as for `register(_:root:)`.
  public func register<Content: View>(_ section: AppSection,
                                      badge: @escaping @MainActor () -> Int?,
                                      @ViewBuilder root: @escaping @MainActor () -> Content) {
    insert(section, root: { AnyView(root()) }, badge: badge)
  }

  /// `true` once `section` has a root.
  public func isRegistered(_ section: AppSection) -> Bool {
    entries[section] != nil
  }

  /// A freshly built root view for `section`, or `nil` when none is registered.
  func root(for section: AppSection) -> AnyView? {
    entries[section]?.root()
  }

  /// The badge to show: `badge()` when one is registered and it returns a value > 0, else `nil`. Never traps.
  func badge(for section: AppSection) -> Int? {
    guard let value = entries[section]?.badge?(), value > 0 else { return nil }
    return value
  }

  /// The single insertion path. On a duplicate it logs, calls `onProgrammerError` and returns without replacing.
  private func insert(_ section: AppSection, root: @escaping @MainActor () -> AnyView,
                      badge: (@MainActor () -> Int?)?) {
    guard entries[section] == nil else {
      Logger.pulse(.routing).fault("shell.section.duplicate section=\(section.rawValue, privacy: .public)")
      onProgrammerError("SectionRegistry: duplicate registration for \(section.rawValue)")
      return
    }
    entries[section] = Entry(root: root, badge: badge)
  }

  private static func trap(_ message: String) {
    assertionFailure(message)
  }
}

/// Logs a missing section registration once per section per process.
@MainActor
enum MissingSectionLog {
  private static var reported: Set<AppSection> = []

  static func report(_ section: AppSection) {
    guard reported.insert(section).inserted else { return }
    Logger.pulse(.routing).fault("shell.section.missing section=\(section.rawValue, privacy: .public)")
  }
}
