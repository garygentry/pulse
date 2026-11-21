import Testing
import UIKit
@testable import AppShell

@Suite("Tone.xcassets matches the web theme conversion table")
struct ToneAssetTests {
  typealias Pair = (light: [Double], dark: [Double])

  /// The web theme's `--status-<tone>-{fg,bg,border}` values converted from OKLCh to Display P3 (r, g, b), for the
  /// light (`:root`) and dark (`.dark`) appearances. Kept equal to the README "Tone colours" table.
  static let expected: [Tone: [ToneColorRole: Pair]] = [
    .ok: [.fg: ([0.215, 0.459, 0.247], [0.489, 0.788, 0.517]),
          .bg: ([0.897, 0.977, 0.900], [0.089, 0.165, 0.096]),
          .border: ([0.614, 0.810, 0.627], [0.208, 0.345, 0.221])],
    .warn: [.fg: ([0.537, 0.369, 0.126], [0.883, 0.713, 0.386]),
            .bg: ([1.000, 0.957, 0.829], [0.195, 0.138, 0.044]),
            .border: ([0.888, 0.745, 0.475], [0.416, 0.312, 0.142])],
    .danger: [.fg: ([0.685, 0.201, 0.173], [0.926, 0.483, 0.446]),
              .bg: ([1.000, 0.923, 0.918], [0.218, 0.097, 0.087]),
              .border: ([0.907, 0.667, 0.650], [0.470, 0.240, 0.220])],
    .info: [.fg: ([0.185, 0.379, 0.690], [0.476, 0.671, 0.920]),
            .bg: ([0.903, 0.955, 1.000], [0.081, 0.144, 0.225]),
            .border: ([0.626, 0.757, 0.925], [0.215, 0.330, 0.477])],
    .pending: [.fg: ([0.429, 0.276, 0.681], [0.699, 0.597, 0.920]),
               .bg: ([0.954, 0.933, 1.000], [0.150, 0.119, 0.215]),
               .border: ([0.761, 0.703, 0.903], [0.340, 0.284, 0.458])],
    .neutral: [.fg: ([0.356, 0.356, 0.356], [0.645, 0.645, 0.645]),
               .bg: ([0.941, 0.941, 0.941], [0.141, 0.141, 0.141]),
               .border: ([0.806, 0.806, 0.806], [0.281, 0.281, 0.281])],
  ]

  /// The asset resolved for one appearance. `UIColor(named:)` returns a dynamic colour, so it is resolved explicitly.
  static func resolved(_ name: String, _ style: UIUserInterfaceStyle) throws -> UIColor {
    let traits = UITraitCollection(userInterfaceStyle: style)
    let color = try #require(UIColor(named: name, in: AppShellResources.bundle, compatibleWith: traits),
                             "missing \(name)")
    return color.resolvedColor(with: traits)
  }

  @Test func tableCoversEveryToneAndRole() {
    #expect(Set(Self.expected.keys) == Set(Tone.allCases))
    for tone in Tone.allCases {
      #expect(Set(Self.expected[tone]?.keys.map { $0 } ?? []) == Set(ToneColorRole.allCases), "\(tone)")
    }
  }

  @Test func assetNamesAreNamespaced() {
    #expect(ToneColorRole.fg.assetName(for: .ok) == "Tone/ok/fg")
    #expect(ToneColorRole.border.assetName(for: .neutral) == "Tone/neutral/border")
  }

  @Test(arguments: Tone.allCases) func assetsResolveAndMatch(_ tone: Tone) throws {
    let p3 = try #require(CGColorSpace(name: CGColorSpace.displayP3))
    for role in ToneColorRole.allCases {
      let name = role.assetName(for: tone)
      let pair = try #require(Self.expected[tone]?[role], "no expected value for \(name)")
      for (style, want) in [(UIUserInterfaceStyle.light, pair.light), (.dark, pair.dark)] {
        let color = try Self.resolved(name, style)
        let got = try #require(color.cgColor.converted(to: p3, intent: .defaultIntent, options: nil)?.components)
        try #require(got.count >= 4)
        for i in 0..<3 {
          #expect(abs(Double(got[i]) - want[i]) <= 0.0015, "\(name) \(style.rawValue) component \(i): \(got[i])")
        }
        #expect(abs(Double(got[3]) - 1) <= 0.0015, "\(name) alpha")
      }
    }
  }

  @Test func lightAndDarkDiffer() throws {
    for tone in Tone.allCases {
      for role in ToneColorRole.allCases {
        let name = role.assetName(for: tone)
        let light = try Self.resolved(name, .light)
        let dark = try Self.resolved(name, .dark)
        #expect(light != dark, "\(name) has no distinct dark appearance")
      }
    }
  }
}
