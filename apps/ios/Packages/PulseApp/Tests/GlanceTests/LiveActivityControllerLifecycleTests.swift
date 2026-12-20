import ActivityKit
import ConnectionStore
import Foundation
import GlanceCore
import GlanceWidgetsUI
import Notifications
import PulseKit
import PulseTestSupport
import Testing
@testable import Glance

/// End-all, capability loss, relaunch reconciliation and re-render of `LiveActivityController`, over fakes.
@MainActor
@Suite struct LiveActivityControllerLifecycleTests {
  nonisolated static let fps = ["000000000000000a", "000000000000000b"]
  nonisolated static let otherKey = GlanceServerKey(validating: "00000000-0000-4000-8000-0000000000a2")!

  /// Starts the controller, then follows `fps` on the push server.
  static func startAndFollow(_ rig: LiveActivityRig) async {
    await rig.controller.start()
    rig.activities.immediateToken = LiveActivityRig.token
    for fp in fps {
      #expect(await rig.controller.follow(WriteFixtures.alert(fp), silences: [], on: LiveActivityRig.server)
        == .following)
      rig.advanceWall(by: 10)
    }
  }

  static func content(_ fp: String, staleDate: Date? = nil) -> ActivityContent<AlertActivityState> {
    ActivityContent(state: AlertActivityStateBuilder.state(for: WriteFixtures.alert(fp), silences: []),
                    staleDate: staleDate)
  }

  static func activity(_ id: String, fp: String, key: GlanceServerKey = LiveActivityRig.serverKey,
                       token: Data? = nil) -> FakeActivity {
    let activity = FakeActivity(id: id, attributes: AlertActivityAttributes(server: key, fingerprint: fp),
                                content: content(fp, staleDate: LiveActivityRig.base.addingTimeInterval(900)))
    activity.pushToken = token
    return activity
  }

  // MARK: End-all from identity changes

  struct EndRow: Sendable, CustomTestStringConvertible {
    let change: DeviceIdentityChange
    let immediate: Bool
    var testDescription: String { "\(change)" }
  }

  nonisolated static let endRows: [EndRow] = [
    EndRow(change: .turnedOff(LiveActivityRig.server), immediate: false),
    EndRow(change: .moved(from: LiveActivityRig.server, to: LiveActivityRig.otherServer), immediate: false),
    EndRow(change: .revoked(LiveActivityRig.server), immediate: false),
    EndRow(change: .serverRemoved(LiveActivityRig.server), immediate: true),
  ]

  @Test(arguments: endRows)
  func identityChangeEndsEveryActivityOnThatServer(_ row: EndRow) async throws {
    let rig = LiveActivityRig()
    await Self.startAndFollow(rig)
    let publishes = rig.sink.published.count
    rig.identity.yield(row.change)
    await rig.settle()

    let now = rig.now
    let expected: ActivityUIDismissalPolicy = row.immediate
      ? .immediate : .after(now.addingTimeInterval(LiveActivityController.seconds(GlanceTiming.liveActivityDismissAfter)))
    #expect(rig.activities.requested.count == 2)
    for activity in rig.activities.requested {
      #expect(activity.ends.count == 1)
      let end = try #require(activity.ends.first)
      #expect(end.policy == expected)
      let staleDate = try #require(end.content?.staleDate)
      #expect(staleDate <= now)
      #expect(end.content?.state == activity.content.state)
    }
    #expect(rig.transport.unfollowCalls.isEmpty)
    #expect(rig.controller.follows.isEmpty)
    #expect(rig.sink.published.count == publishes + 1)
    #expect(rig.sink.published.last == [])
  }

  @Test func enabledAndStatusChangesAreIgnored() async {
    let rig = LiveActivityRig()
    await Self.startAndFollow(rig)
    rig.identity.yield(.enabled(LiveActivityRig.server))
    await rig.settle()
    #expect(rig.controller.follows.count == 2)
    #expect(rig.activities.requested.allSatisfy { $0.ends.isEmpty })
  }

  @Test func endAllIsIdempotentAndScopedToTheServer() async {
    let rig = LiveActivityRig()
    await Self.startAndFollow(rig)
    await rig.controller.endAll(on: LiveActivityRig.otherServer, cause: .turnedOff)
    #expect(rig.controller.follows.count == 2)
    await rig.controller.endAll(on: LiveActivityRig.server, cause: .turnedOff)
    let publishes = rig.sink.published.count
    await rig.controller.endAll(on: LiveActivityRig.server, cause: .turnedOff)
    #expect(rig.sink.published.count == publishes)
    #expect(rig.activities.requested.allSatisfy { $0.ends.count == 1 })
  }

  @Test func endedActivityReportedLaterSendsNoDelete() async {
    let rig = LiveActivityRig()
    await Self.startAndFollow(rig)
    await rig.controller.endAll(on: LiveActivityRig.server, cause: .revoked)
    rig.activities.requested.forEach { $0.emitPhase(.ended) }
    await rig.settle()
    #expect(rig.transport.unfollowCalls.isEmpty)
  }

  // MARK: Capability loss

  @Test func capabilityLossEndsStaleWithDelete() async throws {
    let rig = LiveActivityRig()
    await Self.startAndFollow(rig)
    rig.capabilities = ["push", KnownCapability.writes]
    await rig.controller.capabilitiesChanged()
    let now = rig.now
    for activity in rig.activities.requested {
      let end = try #require(activity.ends.first)
      #expect(end.policy == .after(now.addingTimeInterval(900)))
      #expect(try #require(end.content?.staleDate) <= now)
    }
    #expect(Set(rig.transport.unfollowCalls) == Set(Self.fps))
    #expect(rig.controller.follows.isEmpty)
  }

  @Test func emptyCapabilityListIsNoLoss() async {
    let rig = LiveActivityRig()
    await Self.startAndFollow(rig)
    rig.capabilities = []
    await rig.controller.capabilitiesChanged()
    #expect(rig.controller.follows.count == 2)
    #expect(rig.activities.requested.allSatisfy { $0.ends.isEmpty })
    #expect(rig.transport.unfollowCalls.isEmpty)
  }

  @Test func capabilityPresentIsNoLoss() async {
    let rig = LiveActivityRig()
    await Self.startAndFollow(rig)
    await rig.controller.capabilitiesChanged()
    #expect(rig.controller.follows.count == 2)
  }

  // MARK: Reconciliation

  @Test func reconciliationAdoptsEndsAndDrops() async throws {
    let rig = LiveActivityRig()
    let started = LiveActivityRig.base.addingTimeInterval(-600)
    let updated = LiveActivityRig.base.addingTimeInterval(-60)
    let adoptToken = Data(repeating: 0x0A, count: 32)
    let adopted = Self.activity("a", fp: "000000000000000a", token: adoptToken)
    let adoptedQuiet = Self.activity("q", fp: "000000000000000e")
    let orphan = Self.activity("o", fp: "000000000000000b")
    let foreign = Self.activity("f", fp: "000000000000000c", key: Self.otherKey)
    let ended = Self.activity("x", fp: "0000000000000010")
    ended.phase = .ended
    rig.activities.running = [adopted, adoptedQuiet, orphan, foreign, ended]
    rig.sink.stored = [
      MirroredFollow(server: LiveActivityRig.serverKey, fingerprint: "000000000000000a", activityID: "a",
                     startedAt: started, lastUpdateAt: updated),
      MirroredFollow(server: LiveActivityRig.serverKey, fingerprint: "000000000000000e", activityID: "q",
                     startedAt: started, lastUpdateAt: nil),
      MirroredFollow(server: LiveActivityRig.serverKey, fingerprint: "000000000000000d", activityID: "gone",
                     startedAt: started, lastUpdateAt: nil),
    ]

    await rig.controller.start()

    // Adopted, with the mirror's times; the one with a token is re-PUT with the original startedAt.
    #expect(rig.controller.follows.map(\.fingerprint) == ["000000000000000a", "000000000000000e"])
    let entry = try #require(rig.controller.follows.first)
    #expect(entry.startedAt == started)
    #expect(entry.lastUpdateAt == updated)
    #expect(rig.transport.followCalls == [.init(fingerprint: "000000000000000a",
                                                token: String(repeating: "0a", count: 32), startedAt: started)])
    #expect(adopted.ends.isEmpty)
    #expect(adoptedQuiet.ends.isEmpty)

    // The orphan ends now and is DELETEd; the foreign-server activity ends now without a DELETE.
    #expect(orphan.ends.map(\.policy) == [.immediate])
    #expect(foreign.ends.map(\.policy) == [.immediate])
    #expect(try #require(foreign.ends.first?.content?.staleDate) <= rig.now)
    #expect(ended.ends.isEmpty)

    // Mirror-only follow is DELETEd and dropped.
    #expect(Set(rig.transport.unfollowCalls) == ["000000000000000b", "000000000000000d"])
    #expect(rig.sink.published.last?.map(\.activityID) == ["a", "q"])

    // Idempotent.
    let publishes = rig.sink.published.count
    await rig.controller.start()
    #expect(rig.sink.published.count == publishes)
    #expect(rig.transport.followCalls.count == 1)
  }

  @Test func reconciliationWithoutPushServerEndsEverything() async {
    let rig = LiveActivityRig()
    rig.pushServer = nil
    let activity = Self.activity("a", fp: "000000000000000a")
    rig.activities.running = [activity]
    rig.sink.stored = [MirroredFollow(server: LiveActivityRig.serverKey, fingerprint: "000000000000000a",
                                      activityID: "a", startedAt: LiveActivityRig.base, lastUpdateAt: nil)]
    rig.credentialValue = nil
    await rig.controller.start()
    #expect(activity.ends.map(\.policy) == [.immediate])
    #expect(rig.controller.follows.isEmpty)
    #expect(rig.transport.unfollowCalls.isEmpty)
    #expect(rig.sink.published.last == [])
  }

  @Test func reconciliationRetriesFailedDeletes() async {
    let rig = LiveActivityRig()
    rig.activities.immediateToken = LiveActivityRig.token
    _ = await rig.controller.follow(WriteFixtures.alert("000000000000000a"), silences: [], on: LiveActivityRig.server)
    rig.transport.scriptUnfollow(.failure(.unreachable(.refused)))
    await rig.controller.unfollow(fingerprint: "000000000000000a", on: LiveActivityRig.server)
    #expect(rig.controller.failedDeletes == ["000000000000000a"])
    rig.activities.running = []
    rig.sink.stored = []
    await rig.controller.start()
    #expect(rig.transport.unfollowCalls == ["000000000000000a", "000000000000000a"])
    #expect(rig.controller.failedDeletes.isEmpty)
  }

  @Test func startObservesEnablement() async {
    let rig = LiveActivityRig()
    await rig.controller.start()
    #expect(rig.controller.activitiesEnabled)
    rig.activities.enablement.yield(false)
    await rig.settle()
    #expect(rig.controller.activitiesEnabled == false)
  }

  // MARK: Re-render

  @Test func refreshReissuesContentWithoutTouchingLastUpdateAt() async throws {
    let rig = LiveActivityRig()
    await Self.startAndFollow(rig)
    let stale = rig.activities.requested[1]
    stale.emitPhase(.stale)
    await rig.settle()
    let before = rig.activities.requested.map(\.content)
    let lastUpdates = rig.controller.follows.map(\.lastUpdateAt)
    let publishes = rig.sink.published.count

    await rig.controller.refreshRenderedActivities()

    for (activity, old) in zip(rig.activities.requested, before) {
      #expect(activity.updates.count == 1)
      let update = try #require(activity.updates.first)
      #expect(update.state == old.state)
      #expect(update.staleDate == old.staleDate)
      #expect(update.relevanceScore == old.relevanceScore)
    }
    // The echo on the content stream is not an update.
    for activity in rig.activities.requested { activity.emitContent(activity.content) }
    await rig.settle()
    #expect(rig.controller.follows.map(\.lastUpdateAt) == lastUpdates)
    #expect(rig.sink.published.count == publishes)
  }

  @Test func refreshSkipsEndedActivities() async {
    let rig = LiveActivityRig()
    await Self.startAndFollow(rig)
    rig.activities.requested[0].phase = .ended
    await rig.controller.refreshRenderedActivities()
    #expect(rig.activities.requested[0].updates.isEmpty)
    #expect(rig.activities.requested[1].updates.count == 1)
  }
}
