import ConnectionStore
import Foundation
import PulseKit
import PulseTestSupport
@testable import Monitoring

/// Builds timeline `ViewStore`s over a `FakeStoreContext`, a swappable reader and a `TestClock` wall clock.
@MainActor
final class ViewStoreHarness {
  let context: FakeStoreContext
  /// What the reader resolver returns right now.
  var current: (any MonitoringReader)?
  let clock = TestClock()
  let wallClock: @Sendable () -> Date
  var screenID = "timeline"
  /// Values passed to `onApply` by every store this harness built, in order.
  private(set) var applied: [TimelinePayload] = []

  init(active: SavedServer? = Fixtures.a, reader: (any MonitoringReader)? = nil) {
    context = FakeStoreContext(active: active)
    current = reader
    wallClock = clock.wallClock(base: Date(timeIntervalSince1970: 1_795_132_800))
  }

  func makeStore(server: SavedServer = Fixtures.a) -> ViewStore<TimelinePayload> {
    let store = ViewStore<TimelinePayload>(
      view: .timeline, server: server, context: context,
      readerResolver: { [unowned self] in self.current },
      wallClock: wallClock,
      screen: { [unowned self] in self.screenID },
      fetch: { reader throws(PulseError) in try await reader.timeline() })
    store.onApply = { [unowned self] value in self.applied.append(value) }
    return store
  }
}

/// Lets queued main-actor and reader work run, for assertions that something did NOT happen.
func drain(isolation: isolated (any Actor)? = #isolation, yields: Int = 200) async {
  for _ in 0..<yields { await Task.yield() }
}

extension ViewStore {
  /// The `receivedAt` of a loaded phase.
  var receivedAt: Date? {
    if case .loaded(let at) = phase { return at }
    return nil
  }
}
