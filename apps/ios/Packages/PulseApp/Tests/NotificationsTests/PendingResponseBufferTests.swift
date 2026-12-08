import Foundation
import NotificationsCore
import PulseKit
import PulseTestSupport
import Testing
@testable import Notifications

@MainActor
@Suite("PendingResponseBuffer", .timeLimit(.minutes(1)))
struct PendingResponseBufferTests {
  final class Releases {
    var items: [(UInt64, PendingResponseBuffer.Release)] = []
    var sequences: [UInt64] { items.map(\.0) }
    var kinds: [PendingResponseBuffer.Release] { items.map(\.1) }
  }

  static func response(_ sequence: UInt64) -> CapturedResponse {
    CapturedResponse(sequence: sequence,
                     notification: PayloadInterpreter.interpret(userInfo: [:], deliveredAt: Date(timeIntervalSince1970: 0)),
                     action: .open)
  }

  func make(_ clock: TestClock) -> PendingResponseBuffer {
    PendingResponseBuffer(clock: clock, hold: Timing.tapReadinessHold)
  }

  func attach(_ buffer: PendingResponseBuffer) -> Releases {
    let releases = Releases()
    buffer.attach { releases.items.append(($0.sequence, $1)) }
    return releases
  }

  @Test("The hold is 1.5 s")
  func holdIsOnePointFive() { #expect(Timing.tapReadinessHold == .milliseconds(1500)) }

  @Test("Released .ready after markReady")
  func releasedReadyAfterMarkReady() {
    let buffer = make(TestClock())
    let releases = attach(buffer)
    buffer.receive(Self.response(1))
    #expect(releases.items.isEmpty)
    buffer.markReady()
    #expect(releases.sequences == [1])
    #expect(releases.kinds == [.ready])
  }

  @Test("Latest only: a newer response replaces the held one and restarts the hold")
  func latestOnly() async {
    let clock = TestClock()
    let buffer = make(clock)
    let releases = attach(buffer)
    buffer.receive(Self.response(1))
    #expect(await clock.waitForSleepers(1))
    await clock.advance(by: .milliseconds(1000))
    buffer.receive(Self.response(2))
    #expect(await clock.waitForSleepers(1))
    await clock.advance(by: .milliseconds(1000))
    #expect(releases.items.isEmpty, "the hold restarted at the second receive")
    await clock.advance(by: .milliseconds(500))
    #expect(await mainEventually { !releases.items.isEmpty })
    #expect(releases.sequences == [2])
    #expect(releases.kinds == [.holdExpired])
  }

  @Test("A stale sequence is dropped")
  func staleDropped() {
    let buffer = make(TestClock())
    let releases = attach(buffer)
    buffer.receive(Self.response(5))
    buffer.receive(Self.response(3))
    buffer.receive(Self.response(5))
    buffer.markReady()
    #expect(releases.sequences == [5])
    buffer.receive(Self.response(4))
    #expect(releases.sequences == [5])
  }

  @Test("A response received before attach is released after attach and markReady")
  func receiveBeforeAttach() {
    let buffer = make(TestClock())
    buffer.receive(Self.response(1))
    let releases = attach(buffer)
    #expect(releases.items.isEmpty)
    buffer.markReady()
    #expect(releases.sequences == [1])
    #expect(releases.kinds == [.ready])
  }

  @Test("markReady before attach: attach releases .ready")
  func readyBeforeAttach() {
    let buffer = make(TestClock())
    buffer.receive(Self.response(1))
    buffer.markReady()
    let releases = attach(buffer)
    #expect(releases.kinds == [.ready])
  }

  @Test("After 1.5 s released .holdExpired once; a later markReady releases nothing")
  func holdExpiry() async {
    let clock = TestClock()
    let buffer = make(clock)
    let releases = attach(buffer)
    buffer.receive(Self.response(1))
    #expect(await clock.waitForSleepers(1))
    await clock.advance(by: .milliseconds(1499))
    #expect(releases.items.isEmpty)
    await clock.advance(by: .milliseconds(1))
    #expect(await mainEventually { !releases.items.isEmpty })
    #expect(releases.sequences == [1])
    #expect(releases.kinds == [.holdExpired])
    buffer.markReady()
    await clock.advance(by: .seconds(5))
    for _ in 0..<100 { await Task.yield() }
    #expect(releases.items.count == 1)
  }

  @Test("An expiry with no sink is released .holdExpired on attach")
  func expiryWithoutSink() async {
    let clock = TestClock()
    let buffer = make(clock)
    buffer.receive(Self.response(1))
    #expect(await clock.waitForSleepers(1))
    await clock.advance(by: .milliseconds(1500))
    #expect(await mainEventually { buffer.heldExpired })
    let releases = attach(buffer)
    #expect(releases.kinds == [.holdExpired])
    buffer.markReady()
    #expect(releases.items.count == 1)
  }

  @Test("After ready, a response is released at once")
  func immediateAfterReady() {
    let clock = TestClock()
    let buffer = make(clock)
    let releases = attach(buffer)
    buffer.markReady()
    buffer.receive(Self.response(1))
    buffer.receive(Self.response(2))
    #expect(releases.sequences == [1, 2])
    #expect(releases.kinds == [.ready, .ready])
  }

  @Test("A second markReady is a no-op")
  func secondMarkReadyNoOp() {
    let buffer = make(TestClock())
    let releases = attach(buffer)
    buffer.receive(Self.response(1))
    buffer.markReady()
    buffer.markReady()
    #expect(releases.sequences == [1])
    #expect(buffer.isReady)
  }
}
