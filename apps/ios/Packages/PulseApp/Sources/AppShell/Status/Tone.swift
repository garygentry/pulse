import SwiftUI

/// The web UI's six tones. Every status in the app is shown in one of them.
public enum Tone: String, CaseIterable, Sendable, Hashable, Codable {
  case ok, warn, danger, info, pending, neutral
}

extension Tone {
  /// Text and icon colour for this tone. It meets AA (4.5:1) on `background`, like the web's `--status-<tone>-fg`.
  /// Resolves the asset `Tone/<tone>/fg` from AppShell's resource bundle, with light and dark variants.
  public var foreground: Color { Color(ToneColorRole.fg.assetName(for: self), bundle: .module) }

  /// Tinted surface for chips and banners (`--status-<tone>-bg`). Asset `Tone/<tone>/bg`.
  public var background: Color { Color(ToneColorRole.bg.assetName(for: self), bundle: .module) }

  /// Edge of the tinted surface (`--status-<tone>-border`). Asset `Tone/<tone>/border`.
  public var border: Color { Color(ToneColorRole.border.assetName(for: self), bundle: .module) }

  /// Supporting text: addresses, row labels, hints and section headers. The system secondary label colour is below
  /// AA (4.5:1) on the light backgrounds, so supporting text uses the neutral tone's foreground, which meets AA on
  /// the system backgrounds in both appearances (the web's muted foreground).
  public static var supportingText: Color { Tone.neutral.foreground }
}

/// The three colour roles of a tone in `Tone.xcassets`. Internal; tests use it through `@testable import`.
enum ToneColorRole: String, CaseIterable, Sendable {
  case fg, bg, border

  /// The asset catalog name, `Tone/<tone>/<role>` (namespaced folders).
  func assetName(for tone: Tone) -> String { "Tone/\(tone.rawValue)/\(rawValue)" }
}
