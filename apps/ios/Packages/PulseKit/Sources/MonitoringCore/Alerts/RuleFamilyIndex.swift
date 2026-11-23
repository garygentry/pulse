import Foundation
import PulseKit

/// Rule name → family. The first rule with a name, in server order, wins.
public struct RuleFamilyIndex: Sendable, Equatable {
  /// The family of an alert with no matching rule.
  public static let ungrouped = "ungrouped"

  private let families: [String: String]

  /// Builds the index in one pass over `rules`.
  public init(_ rules: [RuleState]) {
    var families: [String: String] = [:]
    families.reserveCapacity(rules.count)
    for rule in rules where families[rule.name] == nil {
      families[rule.name] = rule.family
    }
    self.families = families
  }

  /// The family of the first rule named `name`, else `ungrouped`. An empty family string is returned as is.
  public func family(of name: String) -> String {
    families[name] ?? Self.ungrouped
  }
}
