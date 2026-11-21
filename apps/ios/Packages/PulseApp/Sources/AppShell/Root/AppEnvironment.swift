import SwiftUI

/// Presents the add-server flow. AppShell cannot import Onboarding, so the app target injects this.
public struct AddServerAction: Sendable {
  private let action: @MainActor @Sendable () -> Void

  /// Wraps `action`.
  public init(_ action: @escaping @MainActor @Sendable () -> Void) {
    self.action = action
  }

  /// Runs the action.
  @MainActor public func callAsFunction() {
    action()
  }
}

extension EnvironmentValues {
  /// The section registry read by `RootView`. `nil` renders placeholders.
  @Entry public var sectionRegistry: SectionRegistry? = nil
  /// The add-server action; `nil` hides "Add server" in the switcher.
  @Entry public var addServerAction: AddServerAction? = nil
}
