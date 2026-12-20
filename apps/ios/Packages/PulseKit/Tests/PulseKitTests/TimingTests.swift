import Testing
import PulseKit

@Suite struct TimingTests {
  @Test("Every timing constant has its stated value")
  func values() {
    #expect(Timing.stale == .seconds(15))
    #expect(Timing.sessionTimeout == .seconds(8))
    #expect(Timing.readTimeout == .seconds(15))
    #expect(Timing.streamConnect == .seconds(10))
    #expect(Timing.streamIdle == .seconds(60))
    #expect(Timing.defaultRetryFloor == .seconds(10))
    #expect(Timing.reconnectCap == .seconds(60))
    #expect(Timing.claimHold == .seconds(30))
    #expect(Timing.removalCleanup == .seconds(5))
    #expect(Timing.scanDebounce == .seconds(2))
    #expect(Timing.pushWriteTimeout == .seconds(10))
    #expect(Timing.apnsTokenWait == .seconds(5))
    #expect(Timing.tapReadinessHold == .milliseconds(1500))
    #expect(Timing.pushActivationRefresh == .seconds(24 * 60 * 60))
    #expect(Timing.pushBackgroundRefresh == .seconds(24 * 60 * 60))
    #expect(Timing.actionCompletionCap == .seconds(5))
    #expect(Timing.actionReadinessHold == .seconds(3))
  }

  @Test("The stream idle backstop sits above the stale threshold")
  func idleAboveStale() {
    #expect(Timing.streamIdle > Timing.stale)
  }
}
