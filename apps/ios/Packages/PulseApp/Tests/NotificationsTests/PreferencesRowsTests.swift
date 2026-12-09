import PulseKit
import SwiftUI
import Testing
@testable import Notifications

@MainActor
@Suite("Preferences rows")
struct PreferencesRowsTests {
  @Test("Flipping one toggle calls onChange once, changing only that severity",
        arguments: PreferenceSeverity.allCases)
  func toggleCallsOnChangeOnceWithOnlyThatSeverity(_ severity: PreferenceSeverity) {
    var received: [NotificationPreferences] = []
    let rows = PreferencesRows(preferences: .defaults, isPendingSync: false, onChange: { received.append($0) })
    rows.binding(severity).wrappedValue = false
    var expected = NotificationPreferences.defaults
    expected[keyPath: severity.keyPath] = false
    #expect(received == [expected])
    for other in PreferenceSeverity.allCases where other != severity {
      #expect(received.first?[keyPath: other.keyPath] == true)
    }
  }

  @Test("Setting a toggle to its current value calls nothing", arguments: PreferenceSeverity.allCases)
  func sameValueCallsNothing(_ severity: PreferenceSeverity) {
    var calls = 0
    let preferences = NotificationPreferences(critical: true, warning: false, info: true)
    let rows = PreferencesRows(preferences: preferences, isPendingSync: true, onChange: { _ in calls += 1 })
    let binding = rows.binding(severity)
    #expect(binding.wrappedValue == preferences[keyPath: severity.keyPath])
    binding.wrappedValue = preferences[keyPath: severity.keyPath]
    #expect(calls == 0)
  }

  @Test("Severities are critical, warning, info in that order")
  func severityOrder() {
    #expect(PreferenceSeverity.allCases.map(\.rawValue) == ["critical", "warning", "info"])
  }
}
