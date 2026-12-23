import Foundation
import GlanceCore
import PulseKit
import Testing
@testable import GlanceWidgetsUI

@Suite("Widget VoiceOver labels")
struct WidgetAccessibilityLabelTests {
  typealias F = WidgetUIFixtures
  static let locale = Locale(identifier: "en_US")

  static func entry(_ state: WidgetState, nickname: String? = "Example", pinned: Bool = false) -> GlanceEntry {
    GlanceEntry(date: F.now, state: state, server: EngineFixtures.key, nickname: nickname, isPinnedElsewhere: pinned)
  }

  static func label(_ entry: GlanceEntry) -> String { WidgetAccessibility.label(for: entry, locale: locale) }

  @Test("The label names the server, says pinned, the count, the staleness and the age")
  func staleLabel() {
    let label = Self.label(Self.entry(.stale(F.snap(alerts: 3, fetchedAgo: 42 * 60)), pinned: true))
    #expect(label.hasPrefix("Example, pinned."))
    #expect(label.contains("3 firing."))
    #expect(label.contains("Stale."))
    #expect(label.contains("42 minutes ago"))
  }

  @Test("Not pinned elsewhere: no pinned marker")
  func notPinned() {
    let label = Self.label(Self.entry(.current(F.snap(alerts: 2, fetchedAgo: 60))))
    #expect(label.hasPrefix("Example."))
    #expect(!label.contains("pinned"))
    #expect(label.contains("2 firing."))
    #expect(label.contains("1 minute ago"))
  }

  @Test("Data fetched at the entry's own instant is from now, not \"in 0 seconds\"")
  func freshAge() {
    let label = Self.label(Self.entry(.current(F.snap(alerts: 2, fetchedAgo: 0))))
    #expect(label == "Example. 2 firing. Data from now.")
  }

  @Test("Unreachable and not-current labels say so with the data's age")
  func degradedStates() {
    let unreachable = Self.label(Self.entry(.unreachable(last: F.snap(alerts: 1, fetchedAgo: 7200,
                                                                         error: .unreachable))))
    #expect(unreachable.contains("Unreachable."))
    #expect(unreachable.contains("1 firing."))
    #expect(unreachable.contains("2 hours ago"))
    let notCurrent = Self.label(Self.entry(.alertDataNotCurrent(F.snap(alerts: 0, alertsOK: false, fetchedAgo: 600),
                                                                lastGood: .at(F.now))))
    #expect(notCurrent.contains("Alert data not current."))
    #expect(notCurrent.contains("10 minutes ago"))
  }

  @Test("States without values carry no age or count")
  func noValues() {
    let label = Self.label(Self.entry(.loading))
    #expect(label == "Example. Loading.")
    #expect(Self.label(Self.entry(.notSetUp, nickname: nil)) == "Set up Pulse.")
  }

  @Test("Circular and inline labels include the nickname they do not draw")
  func accessoryLabelsNameTheServer() {
    // Circular and inline draw no nickname; their label is the same combined label, so it still names the server.
    for (name, state) in F.everyState where state != .notSetUp {
      #expect(Self.label(Self.entry(state, nickname: "Example")).hasPrefix("Example"), "\(name)")
    }
  }

  @Test("Alert rows read severity, name and target")
  func rowLabel() {
    let target = TargetRef(id: "host-1.example.com", kind: .known(.host))
    #expect(AlertRowView.accessibilityLabel(F.alert(1, target: target))
              == "Critical, ExampleAlert1, host-1.example.com")
    #expect(AlertRowView.accessibilityLabel(F.alert(2)) == "Critical, ExampleAlert2")
  }
}
