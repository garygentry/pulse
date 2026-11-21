/// A Lucide icon name used by a web-pinned status table, mapped to an SF Symbol.
///
/// The set is explicit. A web table entry whose icon has no case here fails `StatusTableParityTests`, so a new web
/// icon cannot reach iOS without a chosen symbol. Raw values are the web's icon tokens.
public enum LucideIcon: String, CaseIterable, Sendable, Hashable {
  case circleCheck = "circle-check"
  case triangleAlert = "triangle-alert"
  case octagonAlert = "octagon-alert"
  case circleHelp = "circle-help"
  case circleMinus = "circle-minus"
  case info
  case bell
  case circleX = "circle-x"
  case clock
  case circleAlert = "circle-alert"
  case hourglass

  /// The SF Symbol shown for this icon.
  public var sfSymbol: String {
    switch self {
    case .circleCheck: "checkmark.circle"
    case .triangleAlert: "exclamationmark.triangle"
    case .octagonAlert: "exclamationmark.octagon"
    case .circleHelp: "questionmark.circle"
    case .circleMinus: "minus.circle"
    case .info: "info.circle"
    case .bell: "bell"
    case .circleX: "xmark.circle"
    case .clock: "clock"
    case .circleAlert: "exclamationmark.circle"
    case .hourglass: "hourglass"
    }
  }
}

/// Lookup from a web icon token to its SF Symbol.
public enum LucideSymbolMap {
  /// The SF Symbol for `lucideName`, or `nil` when the token is not in the explicit map. Callers that build a
  /// presentation from a web token must treat `nil` as a programming error caught by tests, never show a fallback.
  public static func symbol(for lucideName: String) -> String? {
    LucideIcon(rawValue: lucideName)?.sfSymbol
  }
}
