import SwiftUI
import Testing
@testable import AppShell

@MainActor
@Suite("Section registry")
struct SectionRegistryTests {
  /// Collects programmer errors instead of trapping.
  final class Recorder {
    var messages: [String] = []
  }

  /// Counts root builds.
  final class Counter {
    var value = 0
    func bump() -> Bool { value += 1; return true }
  }

  @Test("A new registry has no sections")
  func startsEmpty() {
    let registry = SectionRegistry(onProgrammerError: { _ in Issue.record("unexpected programmer error") })
    for section in AppSection.allCases {
      #expect(!registry.isRegistered(section))
      #expect(registry.root(for: section) == nil)
    }
  }

  @Test("Registering a section makes it registered and builds its root")
  func registers() {
    let registry = SectionRegistry(onProgrammerError: { _ in Issue.record("unexpected programmer error") })
    let built = Counter()
    registry.register(.alerts) {
      if built.bump() { Text(verbatim: "alerts") }
    }
    #expect(registry.isRegistered(.alerts))
    #expect(!registry.isRegistered(.estate))
    #expect(registry.root(for: .alerts) != nil)
    #expect(built.value == 1)
  }

  @Test("Every section can be registered")
  func registersAll() {
    let registry = SectionRegistry(onProgrammerError: { _ in Issue.record("unexpected programmer error") })
    for section in AppSection.allCases {
      registry.register(section) { SectionPlaceholderView(section) }
    }
    #expect(AppSection.allCases.allSatisfy(registry.isRegistered))
  }

  @Test("A duplicate registration calls the recorder and the first root wins")
  func duplicateFirstWins() {
    let recorder = Recorder()
    let registry = SectionRegistry(onProgrammerError: { recorder.messages.append($0) })
    let builtFirst = Counter()
    let builtSecond = Counter()
    registry.register(.timeline) {
      if builtFirst.bump() { Text(verbatim: "first") }
    }
    registry.register(.timeline) {
      if builtSecond.bump() { Text(verbatim: "second") }
    }
    #expect(recorder.messages.count == 1)
    #expect(recorder.messages.first?.contains("timeline") == true)
    _ = registry.root(for: .timeline)
    #expect(builtFirst.value == 1)
    #expect(builtSecond.value == 0)
    #expect(registry.isRegistered(.timeline))
  }

  /// A mutable badge source.
  final class Box {
    var n: Int?
  }

  @Test("The badge follows its source and hides for nil, zero and negative values")
  func badgeFollowsSource() {
    let registry = SectionRegistry(onProgrammerError: { _ in Issue.record("unexpected programmer error") })
    let box = Box()
    registry.register(.alerts, badge: { box.n }) { Text(verbatim: "alerts") }
    box.n = 3
    #expect(registry.badge(for: .alerts) == 3)
    box.n = 0
    #expect(registry.badge(for: .alerts) == nil)
    box.n = -1
    #expect(registry.badge(for: .alerts) == nil)
    box.n = nil
    #expect(registry.badge(for: .alerts) == nil)
    box.n = 5
    #expect(registry.badge(for: .alerts) == 5)
  }

  @Test("A section registered without a badge, or not registered, has no badge")
  func unbadgedSectionHasNoBadge() {
    let registry = SectionRegistry(onProgrammerError: { _ in Issue.record("unexpected programmer error") })
    registry.register(.estate) { Text(verbatim: "estate") }
    #expect(registry.badge(for: .estate) == nil)
    #expect(registry.badge(for: .timeline) == nil)
  }

  @Test("The badged overload registers the section and builds its root once per call")
  func badgedRegistrationBuildsRoot() {
    let registry = SectionRegistry(onProgrammerError: { _ in Issue.record("unexpected programmer error") })
    let built = Counter()
    registry.register(.alerts, badge: { 1 }) {
      if built.bump() { Text(verbatim: "alerts") }
    }
    #expect(registry.isRegistered(.alerts))
    #expect(built.value == 0)
    #expect(registry.root(for: .alerts) != nil)
    #expect(built.value == 1)
    #expect(registry.root(for: .alerts) != nil)
    #expect(built.value == 2)
  }

  @Test("A duplicate badged registration calls the recorder and the first entry wins")
  func duplicateBadgedRegistrationFirstWins() {
    let recorder = Recorder()
    let registry = SectionRegistry(onProgrammerError: { recorder.messages.append($0) })
    let builtFirst = Counter()
    let builtSecond = Counter()
    registry.register(.alerts) {
      if builtFirst.bump() { Text(verbatim: "first") }
    }
    registry.register(.alerts, badge: { 7 }) {
      if builtSecond.bump() { Text(verbatim: "second") }
    }
    #expect(recorder.messages.count == 1)
    #expect(recorder.messages.first?.contains("alerts") == true)
    _ = registry.root(for: .alerts)
    #expect(builtFirst.value == 1)
    #expect(builtSecond.value == 0)
    #expect(registry.badge(for: .alerts) == nil)

    let recorder2 = Recorder()
    let registry2 = SectionRegistry(onProgrammerError: { recorder2.messages.append($0) })
    registry2.register(.alerts, badge: { 4 }) { Text(verbatim: "first") }
    registry2.register(.alerts) { Text(verbatim: "second") }
    #expect(recorder2.messages.count == 1)
    #expect(registry2.badge(for: .alerts) == 4)
  }

  /// A mutable indicator source.
  final class IndicatorBox {
    var value: SectionIndicator?
    var reads = 0
    func read() -> SectionIndicator? { reads += 1; return value }
  }

  @Test("The indicator follows its source, normalising non-positive counts to nil")
  func indicatorFollowsSource() {
    let registry = SectionRegistry(onProgrammerError: { _ in Issue.record("unexpected programmer error") })
    let box = IndicatorBox()
    registry.register(.settings, indicator: { box.read() }) { Text(verbatim: "settings") }
    let phrase = LocalizedStringResource("test.attention", defaultValue: "Needs attention")
    box.value = .attention(phrase)
    #expect(registry.indicator(for: .settings) == .attention(phrase))
    #expect(registry.badge(for: .settings) == nil)
    box.value = .count(2)
    #expect(registry.indicator(for: .settings) == .count(2))
    #expect(registry.badge(for: .settings) == 2)
    box.value = .count(0)
    #expect(registry.indicator(for: .settings) == nil)
    #expect(registry.badge(for: .settings) == nil)
    box.value = .count(-1)
    #expect(registry.indicator(for: .settings) == nil)
    box.value = nil
    #expect(registry.indicator(for: .settings) == nil)
    let before = box.reads
    _ = registry.indicator(for: .settings)
    _ = registry.indicator(for: .settings)
    #expect(box.reads == before + 2)
    #expect(registry.indicator(for: .timeline) == nil)
  }

  @Test("The badged overload maps its value to a count indicator")
  func badgeOverloadMapsToCount() {
    let registry = SectionRegistry(onProgrammerError: { _ in Issue.record("unexpected programmer error") })
    registry.register(.alerts, badge: { 3 }) { Text(verbatim: "alerts") }
    #expect(registry.indicator(for: .alerts) == .count(3))
    registry.register(.estate) { Text(verbatim: "estate") }
    #expect(registry.indicator(for: .estate) == nil)
  }

  @Test("The indicator overload registers the section and builds its root once per call")
  func indicatorRegistrationBuildsRoot() {
    let registry = SectionRegistry(onProgrammerError: { _ in Issue.record("unexpected programmer error") })
    let built = Counter()
    registry.register(.settings, indicator: { nil }) {
      if built.bump() { Text(verbatim: "settings") }
    }
    #expect(registry.isRegistered(.settings))
    #expect(built.value == 0)
    #expect(registry.root(for: .settings) != nil)
    #expect(built.value == 1)
    #expect(registry.root(for: .settings) != nil)
    #expect(built.value == 2)
  }

  @Test("A duplicate indicator registration calls the recorder and the first entry wins")
  func duplicateIndicatorRegistrationFirstWins() {
    let phrase = LocalizedStringResource("test.attention", defaultValue: "Needs attention")
    let recorder = Recorder()
    let registry = SectionRegistry(onProgrammerError: { recorder.messages.append($0) })
    let builtFirst = Counter()
    let builtSecond = Counter()
    registry.register(.settings) {
      if builtFirst.bump() { Text(verbatim: "first") }
    }
    registry.register(.settings, indicator: { .attention(phrase) }) {
      if builtSecond.bump() { Text(verbatim: "second") }
    }
    #expect(recorder.messages.count == 1)
    #expect(recorder.messages.first?.contains("settings") == true)
    _ = registry.root(for: .settings)
    #expect(builtFirst.value == 1)
    #expect(builtSecond.value == 0)
    #expect(registry.indicator(for: .settings) == nil)

    let recorder2 = Recorder()
    let registry2 = SectionRegistry(onProgrammerError: { recorder2.messages.append($0) })
    registry2.register(.settings, indicator: { .attention(phrase) }) { Text(verbatim: "first") }
    registry2.register(.settings, badge: { 9 }) { Text(verbatim: "second") }
    #expect(recorder2.messages.count == 1)
    #expect(registry2.indicator(for: .settings) == .attention(phrase))
    #expect(registry2.badge(for: .settings) == nil)
  }

  @Test("Sections are listed in tab order with titles and symbols")
  func sectionDisplay() {
    #expect(AppSection.allCases == [.overview, .alerts, .estate, .timeline, .settings])
    let symbols = AppSection.allCases.map(\.symbol)
    #expect(symbols == ["square.grid.2x2", "bell", "server.rack", "clock.arrow.circlepath", "gearshape"])
    let titles = AppSection.allCases.map { String(localized: $0.title) }
    #expect(titles == ["Overview", "Alerts", "Estate", "Timeline", "Settings"])
    #expect(AppSection.allCases.map { $0.title.key } == AppSection.allCases.map { "section.\($0.rawValue)" })
  }

  @Test("Placeholders carry a per-section message")
  func placeholderMessages() {
    #expect(String(localized: SectionPlaceholderView.message(for: .alerts))
      == "Alerts for this server arrive in a later update.")
    #expect(SectionPlaceholderView.message(for: .estate).key == "placeholder.estate")
    #expect(SectionPlaceholderView.message(for: .timeline).key == "placeholder.timeline")
    #expect(SectionPlaceholderView.message(for: .overview).key == "placeholder.unavailable")
    #expect(SectionPlaceholderView.message(for: .settings).key == "placeholder.unavailable")
  }

  @Test("Root mode follows the load state and the saved list")
  func readiness() {
    #expect(ShellReadiness(isLoaded: false, hasServers: false) == .launching)
    #expect(ShellReadiness(isLoaded: false, hasServers: true) == .launching)
    #expect(ShellReadiness(isLoaded: true, hasServers: false) == .onboarding)
    #expect(ShellReadiness(isLoaded: true, hasServers: true) == .ready)
  }

  @Test("The chrome uses the strip in landscape and at accessibility sizes")
  func chromeLayout() {
    #expect(!PulseChromeModifier.usesStrip(verticalSizeClass: .regular, dynamicTypeSize: .large))
    #expect(PulseChromeModifier.usesStrip(verticalSizeClass: .compact, dynamicTypeSize: .large))
    #expect(PulseChromeModifier.usesStrip(verticalSizeClass: .regular, dynamicTypeSize: .accessibility1))
    #expect(PulseChromeModifier.usesStrip(verticalSizeClass: nil, dynamicTypeSize: .accessibility5))
    #expect(!PulseChromeModifier.usesStrip(verticalSizeClass: nil, dynamicTypeSize: .xxxLarge))
  }
}
