import Testing
import GlanceWidgetsUI

@Suite struct GlanceWidgetKindTests {
  @Test("Raw values are pinned: WidgetKit persists them")
  func rawValues() {
    #expect(GlanceWidgetKind.home.rawValue == "PulseHomeWidget")
    #expect(GlanceWidgetKind.lock.rawValue == "PulseLockWidget")
    #expect(GlanceWidgetKind.firingControl.rawValue == "PulseFiringControl")
  }

  @Test("CaseIterable keeps source order")
  func order() {
    #expect(GlanceWidgetKind.allCases == [.home, .lock, .firingControl])
    #expect(GlanceWidgetKind.allCases.map(\.rawValue) == ["PulseHomeWidget", "PulseLockWidget", "PulseFiringControl"])
  }

  @Test("Only the Control Center control is a control")
  func isControl() {
    #expect(GlanceWidgetKind.allCases.filter(\.isControl) == [.firingControl])
  }
}
