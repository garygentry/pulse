import Foundation
import GlanceCore
import Testing
@testable import GlanceWidgetsUI

@Suite("Firing control content")
struct FiringControlContentTests {
  typealias F = EngineFixtures

  static var states: [(String, WidgetState)] { WidgetUIFixtures.everyState }

  @Test("Every widget state maps through FiringControlValue.make")
  func everyStateMaps() throws {
    let firing = try #require(GlanceRoute.firing(server: F.key).url)
    for (name, state) in Self.states {
      let entry = GlanceEntry(date: F.now, state: state, server: state == .notSetUp ? nil : F.key,
                              nickname: "Example", isPinnedElsewhere: false)
      let content = FiringControlContent.make(entry: entry)
      if state == .notSetUp {
        #expect(!content.isSetUp, "\(name)")
        #expect(content.url == GlanceRoute.onboarding.url, "\(name)")
      } else {
        #expect(content.isSetUp, "\(name)")
        #expect(content.value == FiringControlValue.make(state), "\(name)")
        #expect(content.url == firing, "\(name)")
      }
    }
  }

  @Test("A current cache gives the count and the active server's Firing URL, without a fetch")
  func currentFromCache() async throws {
    let (files, dir) = F.container()
    defer { try? FileManager.default.removeItem(at: dir) }
    try F.write(F.mirror(), in: dir)
    try F.write(F.snap(fetched: -60, attempt: -60, writer: .app), in: dir)
    let fetcher = SpyFetcher()
    let recorder = SpyRecorder()
    let content = await FiringControlContent.make(engine: F.engine(files, fetcher: fetcher, recorder: recorder,
                                                                   kind: .firingControl), now: F.now)
    #expect(content == FiringControlContent(value: .count(0), isSetUp: true,
                                            url: try #require(GlanceRoute.firing(server: F.key).url)))
    #expect(fetcher.calls == 0)
    #expect(recorder.records.isEmpty)
  }

  @Test("An old cache is stale, and a due fetch is never made")
  func staleFromCache() async throws {
    let (files, dir) = F.container()
    defer { try? FileManager.default.removeItem(at: dir) }
    try F.write(F.mirror(), in: dir)
    try F.write(F.snap(fetched: -3600, attempt: -3600, writer: .widget), in: dir)
    let fetcher = SpyFetcher()
    let content = await FiringControlContent.make(engine: F.engine(files, fetcher: fetcher, kind: .firingControl),
                                                  now: F.now)
    #expect(content.value == .stale(0))
    #expect(content.isSetUp)
    #expect(fetcher.calls == 0)
  }

  @Test("The URL targets the active server")
  func urlTargetsActiveServer() async throws {
    let (files, dir) = F.container()
    defer { try? FileManager.default.removeItem(at: dir) }
    try F.write(F.mirror([F.server(), F.server(F.other)], active: F.other), in: dir)
    let fetcher = SpyFetcher()
    let content = await FiringControlContent.make(engine: F.engine(files, fetcher: fetcher, kind: .firingControl),
                                                  now: F.now)
    #expect(content.url == GlanceRoute.firing(server: F.other).url)
    #expect(content.url.absoluteString.contains("via=glance"))
    #expect(content.value == .unavailable)
    #expect(fetcher.calls == 0)
  }

  @Test("No saved servers: onboarding URL, not set up, no fetch")
  func notSetUp() async throws {
    let (files, dir) = F.container()
    defer { try? FileManager.default.removeItem(at: dir) }
    try F.write(F.mirror([], active: nil), in: dir)
    let fetcher = SpyFetcher()
    let content = await FiringControlContent.make(engine: F.engine(files, fetcher: fetcher, kind: .firingControl),
                                                  now: F.now)
    #expect(!content.isSetUp)
    #expect(content.value == .unavailable)
    #expect(content.url == GlanceRoute.onboarding.url)
    #expect(fetcher.calls == 0)
  }

  @Test("Label text and symbol per value")
  func label() {
    let url = FiringControlContent.onboardingURL
    let cases: [(FiringControlContent, String, String)] = [
      (FiringControlContent(value: .count(3), isSetUp: true, url: url), "3 firing", "bell"),
      (FiringControlContent(value: .stale(2), isSetUp: true, url: url), "Stale · 2", "clock"),
      (FiringControlContent(value: .unavailable, isSetUp: true, url: url), "Unavailable", "xmark.circle"),
      (FiringControlContent(value: .unavailable, isSetUp: false, url: url), "Set up Pulse", "plus.circle"),
    ]
    for (content, text, symbol) in cases {
      #expect(String(localized: FiringControlLabel.text(for: content)) == text)
      #expect(FiringControlLabel.symbol(for: content) == symbol)
    }
  }
}
