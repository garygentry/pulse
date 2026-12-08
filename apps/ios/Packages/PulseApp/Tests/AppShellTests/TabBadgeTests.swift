import SwiftUI
import Testing
@testable import AppShell

@MainActor
@Suite("Tab badge")
struct TabBadgeTests {
  private let phrase = LocalizedStringResource("test.attention", defaultValue: "Needs attention")

  @Test("A count shows its number, attention shows a glyph, nil shows nothing")
  func labels() {
    #expect(TabBadge.label(for: .count(3)) == Text(3, format: .number))
    #expect(TabBadge.label(for: .count(1024)) == Text(1024, format: .number))
    #expect(TabBadge.label(for: .attention(phrase)) == Text(verbatim: "!"))
    #expect(TabBadge.label(for: nil) == nil)
  }

  @Test("VoiceOver reads the number, the attention phrase, or nothing")
  func accessibilityValues() {
    #expect(TabBadge.accessibilityValue(for: .count(3)) == Text(3, format: .number))
    #expect(TabBadge.accessibilityValue(for: .attention(phrase)) == Text(phrase))
    #expect(TabBadge.accessibilityValue(for: .attention(phrase)) != Text(verbatim: "!"))
    #expect(TabBadge.accessibilityValue(for: nil) == Text(verbatim: ""))
  }
}
