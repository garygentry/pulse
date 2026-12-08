import SwiftUI

/// One section a feature adds to the Settings root, between the servers section and the Diagnostics link.
///
/// `content` builds one or more `Section`s, or nothing. It runs on every evaluation of the Settings list, so it must be
/// cheap, read only `@Observable` state, and do no I/O. A feature with nothing to show returns `AnyView(EmptyView())`,
/// for example when the server lacks the capability it needs; the list then shows no trace of it.
public struct SettingsContribution: Identifiable, Sendable {
  /// Stable and unique among contributions. Not user data and not localised.
  public let id: String
  /// Ascending render order among contributions; ties keep input order.
  public let order: Int
  /// Builds the contributed sections. Cheap, observable reads only, no I/O.
  public let content: @MainActor @Sendable () -> AnyView

  /// Creates a contribution.
  public init(id: String, order: Int, content: @escaping @MainActor @Sendable () -> AnyView) {
    self.id = id
    self.order = order
    self.content = content
  }
}

/// One group a feature adds to the Diagnostics screen, after the built-in sections. It has the same shape as
/// `SettingsContribution`, but is a separate type, so neither screen depends on the other's contract.
///
/// `content` is re-evaluated once a second while Diagnostics is visible. It must be cheap and must never show a secret.
public struct DiagnosticsContribution: Identifiable, Sendable {
  /// Stable and unique among contributions. Not user data and not localised.
  public let id: String
  /// Ascending render order among contributions; ties keep input order.
  public let order: Int
  /// Builds the contributed group. Cheap, observable reads only, no I/O, no secrets.
  public let content: @MainActor @Sendable () -> AnyView

  /// Creates a contribution.
  public init(id: String, order: Int, content: @escaping @MainActor @Sendable () -> AnyView) {
    self.id = id
    self.order = order
    self.content = content
  }
}

/// Orders contributions for rendering.
enum ContributionOrdering {
  /// A stable sort by `order`, ascending; equal orders keep input position. A later element whose `id` was already seen
  /// is dropped, so the first in sorted order wins. Never traps, logs nothing, and `[]` gives `[]`.
  static func ordered<C: Identifiable>(_ items: [C], order: (C) -> Int) -> [C] where C.ID == String {
    let sorted = items.enumerated().sorted { lhs, rhs in
      let left = order(lhs.element), right = order(rhs.element)
      return left != right ? left < right : lhs.offset < rhs.offset
    }
    var seen = Set<String>()
    var result: [C] = []
    result.reserveCapacity(sorted.count)
    for (_, item) in sorted where seen.insert(item.id).inserted {
      result.append(item)
    }
    return result
  }
}

extension SettingsContribution {
  /// `items` in render order: by `order`, ties in input order, later duplicate ids dropped.
  public static func ordered(_ items: [SettingsContribution]) -> [SettingsContribution] {
    ContributionOrdering.ordered(items, order: \.order)
  }
}

extension DiagnosticsContribution {
  /// `items` in render order: by `order`, ties in input order, later duplicate ids dropped.
  public static func ordered(_ items: [DiagnosticsContribution]) -> [DiagnosticsContribution] {
    ContributionOrdering.ordered(items, order: \.order)
  }
}
