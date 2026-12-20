import Foundation
import GlanceCore
import GlanceWidgetsUI
import PulseTestSupport
import Synchronization
import Testing
@testable import Glance

/// Records every reload call in order.
final class RecordingReloader: WidgetReloading {
  enum Call: Equatable, Sendable {
    case timelines(String), controls(String), allTimelines, allControls
  }

  private let log = Mutex<[Call]>([])

  var calls: [Call] { log.withLock { $0 } }
  func count(_ call: Call) -> Int { calls.filter { $0 == call }.count }

  func reloadTimelines(ofKind kind: String) { log.withLock { $0.append(.timelines(kind)) } }
  func reloadControls(ofKind kind: String) { log.withLock { $0.append(.controls(kind)) } }
  func reloadAllTimelines() { log.withLock { $0.append(.allTimelines) } }
  func reloadAllControls() { log.withLock { $0.append(.allControls) } }
}

@MainActor
@Suite("WidgetReloadCoalescer", .timeLimit(.minutes(1)))
struct WidgetReloadCoalescerTests {
  let clock = TestClock()
  let reloader = RecordingReloader()
  let home = RecordingReloader.Call.timelines(GlanceWidgetKind.home.rawValue)
  let lock = RecordingReloader.Call.timelines(GlanceWidgetKind.lock.rawValue)
  let control = RecordingReloader.Call.controls(GlanceWidgetKind.firingControl.rawValue)

  /// Lets window tasks register their sleeps, then advances the test clock.
  func advance(_ duration: Duration) async {
    for _ in 0..<200 { await Task.yield() }
    await clock.advance(by: duration)
    for _ in 0..<200 { await Task.yield() }
  }

  func make() -> WidgetReloadCoalescer { WidgetReloadCoalescer(reloader: reloader, clock: clock) }

  @Test("The first request reloads at once")
  func firstImmediate() {
    let coalescer = make()
    coalescer.request(.kind(.home))
    #expect(reloader.calls == [home])
  }

  @Test("A burst within 30 s gives exactly one trailing reload at the window end")
  func burstTrailing() async {
    let coalescer = make()
    coalescer.request(.kind(.home))
    await advance(.seconds(5))
    for _ in 0..<10 { coalescer.request(.kind(.home)) }
    await advance(.seconds(24))
    #expect(reloader.count(home) == 1)
    await advance(.seconds(1))
    #expect(reloader.count(home) == 2)
    // The trailing reload opened a new window; with no further request it reloads nothing more.
    await advance(.seconds(60))
    #expect(reloader.count(home) == 2)
    // A request after the windows closed is leading-edge again.
    coalescer.request(.kind(.home))
    #expect(reloader.count(home) == 3)
  }

  @Test("No request inside the window → no trailing reload")
  func noTrailingWithoutRequest() async {
    let coalescer = make()
    coalescer.request(.kind(.home))
    await advance(.seconds(30))
    #expect(reloader.count(home) == 1)
    coalescer.request(.kind(.home))
    #expect(reloader.count(home) == 2)
  }

  @Test("Kinds have independent windows")
  func perKind() async {
    let coalescer = make()
    coalescer.request(.kind(.home))
    await advance(.seconds(10))
    coalescer.request(.kind(.lock))
    coalescer.request(.kind(.home))
    #expect(reloader.calls == [home, lock])
    await advance(.seconds(20))
    #expect(reloader.calls == [home, lock, home])
    coalescer.request(.kind(.lock))
    await advance(.seconds(10))
    #expect(reloader.calls == [home, lock, home, lock])
  }

  @Test("The control reloads through reloadControls; allKinds covers every kind")
  func controlUsesReloadControls() {
    let coalescer = make()
    coalescer.request(.allKinds)
    #expect(reloader.calls == [home, lock, control])
    #expect(!reloader.calls.contains(.timelines(GlanceWidgetKind.firingControl.rawValue)))
  }

  @Test("reloadAll reloads everything now and restarts every window")
  func reloadAllResets() async {
    let coalescer = make()
    coalescer.request(.kind(.home))
    await advance(.seconds(20))
    coalescer.request(.kind(.home))  // pending trailing at t+30
    coalescer.reloadAll()
    #expect(reloader.calls == [home, .allTimelines, .allControls])
    // The old window (and its trailing reload) is gone; the new one ends at t+50.
    await advance(.seconds(10))
    #expect(reloader.count(home) == 1)
    coalescer.request(.kind(.home))  // inside the restarted window
    #expect(reloader.count(home) == 1)
    await advance(.seconds(19))
    #expect(reloader.count(home) == 1)
    await advance(.seconds(1))
    #expect(reloader.count(home) == 2)
  }
}
