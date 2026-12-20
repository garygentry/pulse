import Foundation
import GlanceCore
import PulseTestSupport
import Testing
@testable import GlanceWidgetsUI

/// The Live Activity intents and the process-wide handler slots. Serialized: the slots are global.
@MainActor
@Suite(.serialized) struct IntentHandlerTests {
  nonisolated static let server = "00000000-0000-4000-8000-0000000000A1"
  nonisolated static let fingerprint = "0000000000000001"

  /// Records handler calls.
  @MainActor final class Recorder {
    var acks: [(ref: LiveActivityAlertRef, start: ContinuousClock.Instant)] = []
    var unfollows: [LiveActivityAlertRef] = []
  }

  init() {
    GlanceIntentHandlers.acknowledge = nil
    GlanceIntentHandlers.unfollow = nil
  }

  private func install(_ recorder: Recorder) {
    GlanceIntentHandlers.acknowledge = { ref, start in recorder.acks.append((ref, start)) }
    GlanceIntentHandlers.unfollow = { ref in recorder.unfollows.append(ref) }
  }

  private func reset() {
    GlanceIntentHandlers.acknowledge = nil
    GlanceIntentHandlers.unfollow = nil
  }

  // MARK: Parameters

  struct BadRef: Sendable, CustomTestStringConvertible {
    let name: String
    let server: String
    let fingerprint: String
    var testDescription: String { name }
  }

  nonisolated static let badRefs: [BadRef] = [
    BadRef(name: "server not a UUID", server: "not-a-uuid", fingerprint: fingerprint),
    BadRef(name: "empty server", server: "", fingerprint: fingerprint),
    BadRef(name: "uppercase fingerprint", server: server, fingerprint: "00000000000000AB"),
    BadRef(name: "short fingerprint", server: server, fingerprint: "0001"),
    BadRef(name: "long fingerprint", server: server, fingerprint: String(repeating: "0", count: 17)),
    BadRef(name: "empty fingerprint", server: server, fingerprint: ""),
  ]

  @Test(arguments: badRefs)
  func invalidRefIsNil(_ row: BadRef) {
    #expect(LiveActivityAlertRef(server: row.server, fingerprint: row.fingerprint) == nil)
  }

  @Test func validRefAcceptsEitherCaseUUID() throws {
    let upper = try #require(LiveActivityAlertRef(server: Self.server, fingerprint: Self.fingerprint))
    let lower = try #require(LiveActivityAlertRef(server: Self.server.lowercased(), fingerprint: Self.fingerprint))
    #expect(upper == lower)
    #expect(upper.server.description == Self.server)
    #expect(upper.fingerprint == Self.fingerprint)
  }

  @Test(arguments: badRefs)
  func invalidParametersCallNoHandler(_ row: BadRef) async throws {
    let start = Date()
    let recorder = Recorder()
    install(recorder)
    defer { reset() }
    await AcknowledgeAlertIntent.run(server: row.server, fingerprint: row.fingerprint, start: .now)
    await UnfollowAlertIntent.run(server: row.server, fingerprint: row.fingerprint)
    #expect(recorder.acks.isEmpty)
    #expect(recorder.unfollows.isEmpty)
    #expect(try await GlanceLogReader.contains("glance.la.intent.invalid intent=acknowledge", since: start))
    #expect(try await GlanceLogReader.contains("glance.la.intent.invalid intent=unfollow", since: start))
  }

  // MARK: Waiting for the slot

  @Test func emptySlotReturnsNilNoEarlierThanTimeout() async {
    let clock = TestClock()
    final class Box { var done = false; var value: Int?? }
    let box = Box()
    let task = Task { @MainActor in
      box.value = .some(await GlanceIntentHandlers.waitFor({ nil as Int? }, timeout: .seconds(1), clock: clock))
      box.done = true
    }
    for _ in 0..<19 {
      #expect(await clock.waitForSleepers(1))
      await clock.advance(by: .milliseconds(50))
      for _ in 0..<20 { await Task.yield() }
      #expect(!box.done)
    }
    #expect(await clock.waitForSleepers(1))
    await clock.advance(by: .milliseconds(50))
    await task.value
    #expect(box.done)
    #expect(box.value == .some(nil))
  }

  @Test func slotFilledWhileWaitingIsReturned() async {
    let clock = TestClock()
    final class Slot { var value: Int? }
    let slot = Slot()
    let task = Task { @MainActor in
      await GlanceIntentHandlers.waitFor({ slot.value }, timeout: .seconds(1), clock: clock)
    }
    for _ in 0..<3 {
      #expect(await clock.waitForSleepers(1))
      await clock.advance(by: .milliseconds(50))
    }
    slot.value = 7
    #expect(await clock.waitForSleepers(1))
    await clock.advance(by: .milliseconds(50))
    #expect(await task.value == 7)
  }

  @Test func noHandlerWaitsTheInstallWaitAndLogs() async throws {
    let start = Date()
    reset()
    let clock = ContinuousClock()
    let began = clock.now
    await AcknowledgeAlertIntent.run(server: Self.server, fingerprint: Self.fingerprint, start: began)
    let elapsed = began.duration(to: clock.now)
    #expect(GlanceIntentHandlers.installWait == .seconds(1))
    #expect(elapsed >= .seconds(1))
    #expect(elapsed < .milliseconds(1250))
    #expect(try await GlanceLogReader.contains("glance.la.intent.no-handler intent=acknowledge", since: start))
  }

  @Test func unfollowWithoutHandlerLogs() async throws {
    let start = Date()
    reset()
    await UnfollowAlertIntent.run(server: Self.server, fingerprint: Self.fingerprint)
    #expect(try await GlanceLogReader.contains("glance.la.intent.no-handler intent=unfollow", since: start))
  }

  // MARK: Filled slots

  @Test func filledAcknowledgeSlotCalledOnceWithRefAndStart() async throws {
    let recorder = Recorder()
    install(recorder)
    defer { reset() }
    let start = ContinuousClock.now
    await AcknowledgeAlertIntent.run(server: Self.server, fingerprint: Self.fingerprint, start: start)
    let expected = try #require(LiveActivityAlertRef(server: Self.server, fingerprint: Self.fingerprint))
    #expect(recorder.acks.count == 1)
    #expect(recorder.acks.first?.ref == expected)
    #expect(recorder.acks.first?.start == start)
    #expect(recorder.unfollows.isEmpty)
  }

  @Test func filledUnfollowSlotCalledOnceWithRef() async throws {
    let recorder = Recorder()
    install(recorder)
    defer { reset() }
    await UnfollowAlertIntent.run(server: Self.server, fingerprint: Self.fingerprint)
    let expected = try #require(LiveActivityAlertRef(server: Self.server, fingerprint: Self.fingerprint))
    #expect(recorder.unfollows == [expected])
    #expect(recorder.acks.isEmpty)
  }

  @Test func acknowledgeIntentAllowsRunningWhileLocked() {
    #expect(AcknowledgeAlertIntent.authenticationPolicy == .alwaysAllowed)
    #expect(AcknowledgeAlertIntent.isDiscoverable == false)
    let intent = AcknowledgeAlertIntent(server: Self.server, fingerprint: Self.fingerprint)
    #expect(intent.server == Self.server)
    #expect(intent.fingerprint == Self.fingerprint)
  }
}
