import ConnectionStore
import Foundation
import MonitoringCore
import PulseKit
import PulseTestSupport
@testable import Monitoring

/// A `HistoryLoaderHost` over a `FakeStoreContext`, a swappable reader and a `TestClock` for sleeping and the wall
/// clock. Tests keep the host alive: loaders hold it weakly.
@MainActor
final class FakeHistoryHost: HistoryLoaderHost {
  let server: SavedServer
  let fakeContext: FakeStoreContext
  /// What the reader resolver returns right now.
  var current: (any MonitoringReader)?
  let clock = TestClock()
  let wallClock: @Sendable () -> Date
  var isDiscarded = false
  var isBackgrounded = false
  var timelinePausedAt: Date?
  var screenID = "targetDetail"

  init(server: SavedServer = Fixtures.a, reader: (any MonitoringReader)?) {
    self.server = server
    fakeContext = FakeStoreContext(active: server)
    current = reader
    wallClock = clock.wallClock(base: Date(timeIntervalSince1970: 1_795_132_800))
  }

  var context: any MonitoringStoreContext { fakeContext }
  var readerResolver: ReaderResolver { { [weak self] in self?.current } }
  var sleepClock: any Clock<Duration> { clock }

  /// A loader for the host CPU chart of `host:web01` (or `spec`).
  func makeLoader(spec: ChartSpec = FakeHistoryHost.cpuSpec, scope: HistoryScope = .detail) -> HistoryLoader {
    HistoryLoader(spec: spec, scope: scope, host: self)
  }

  static let cpuSpec = ChartSpec(source: .target(drilldownID: "host:web01", query: .hostCPUUtilization),
                                 offeredRanges: RangeID.allCases, defaultRange: nil)
  /// The StubReader op for `cpuSpec` at `range`.
  static func cpuOp(_ range: RangeID? = nil) -> String {
    "targetHistory:host.cpu.utilization:\(range?.rawValue ?? "none")"
  }
}

/// A `.server` error with `code`.
func serverError(_ code: APIErrorCode, retryAfter: Duration? = nil) -> PulseError {
  .server(status: 503, code: .known(code), message: "failed", retryAfter: retryAfter)
}
