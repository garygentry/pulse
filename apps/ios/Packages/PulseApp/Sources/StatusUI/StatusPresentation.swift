import Foundation

/// Badge variant, matching the web's `variant` (`soft` default, `outline`, `dot`).
public enum StatusVariant: String, Sendable, Hashable, Codable { case soft, outline, dot }

/// Everything needed to render a status: always tone + symbol + text.
public struct StatusPresentation: Sendable, Hashable {
  public let tone: Tone
  /// The display text; also the VoiceOver label.
  public let label: LocalizedStringResource
  /// SF Symbol name (via `LucideSymbolMap` for web-pinned tables).
  public let symbol: String
  public let variant: StatusVariant

  public init(tone: Tone, label: LocalizedStringResource, symbol: String, variant: StatusVariant = .soft) {
    self.tone = tone
    self.label = label
    self.symbol = symbol
    self.variant = variant
  }
}

extension StatusPresentation {
  // `LocalizedStringResource` is `Equatable` but not `Hashable`, so the label hashes by its key and table; equality
  // still compares the whole resource.
  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.tone == rhs.tone && lhs.label == rhs.label && lhs.symbol == rhs.symbol && lhs.variant == rhs.variant
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(tone)
    hasher.combine(label.key)
    hasher.combine(label.table)
    hasher.combine(symbol)
    hasher.combine(variant)
  }
}
