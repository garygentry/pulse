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
