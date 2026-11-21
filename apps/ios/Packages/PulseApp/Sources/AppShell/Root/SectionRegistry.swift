import OSLog
import SwiftUI

/// Maps each `AppSection` to its root view. Filled once by the composition root, before the first frame.
///
/// Concurrency: `@MainActor`; registration and lookup happen on the main actor only.
@MainActor
public final class SectionRegistry {
  private var roots: [AppSection: @MainActor () -> AnyView] = [:]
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
    guard roots[section] == nil else {
      Logger.pulse(.routing).fault("shell.section.duplicate section=\(section.rawValue, privacy: .public)")
      onProgrammerError("SectionRegistry: duplicate registration for \(section.rawValue)")
      return
    }
    roots[section] = { AnyView(root()) }
  }

  /// `true` once `section` has a root.
  public func isRegistered(_ section: AppSection) -> Bool {
    roots[section] != nil
  }

  /// A freshly built root view for `section`, or `nil` when none is registered.
  func root(for section: AppSection) -> AnyView? {
    roots[section]?()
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
