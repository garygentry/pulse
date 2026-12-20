import ActivityKit
import ConnectionStore
import Foundation
import GlanceCore
import GlanceWidgetsUI
import PulseKit
import PulseTestSupport
import Testing
@testable import Glance

/// `acknowledgeFromActivity`: deadline, notices and the post-ack content update.
extension LiveActivityControllerTests {
  nonisolated static var ref: LiveActivityAlertRef {
    LiveActivityAlertRef(server: LiveActivityRig.serverKey.description, fingerprint: fp)!
  }

  @Test func ackDeadlineIsReceivedAtPlusWriteDeadline() async throws {
    let rig = LiveActivityRig()
    let receivedAt = ContinuousClock.now.advanced(by: .seconds(-1))
    await rig.controller.acknowledgeFromActivity(Self.ref, receivedAt: receivedAt)
    let budget = try #require(rig.writes.budgets.first)
    #expect(rig.writes.budgets.count == 1)
    // 4.5 s from `receivedAt`: about 1 s of it is already spent.
    #expect(budget <= .milliseconds(3500))
    #expect(budget > .milliseconds(3000))
  }

  @Test func ackPerformsOneLiveActivityAck() async throws {
    let rig = LiveActivityRig()
    await rig.controller.acknowledgeFromActivity(Self.ref, receivedAt: .now)
    let call = try #require(rig.writes.performed.first)
    #expect(rig.writes.performed.count == 1)
    #expect(call.write == .ack(note: nil))
    #expect(call.origin == .liveActivity)
    // Not followed: the fingerprint stands in for the name.
    #expect(call.target == AlertWriteTarget(server: LiveActivityRig.server, fingerprint: Self.fp, alertName: Self.fp))
  }

  @Test func ackTargetUsesTrackedName() async throws {
    let rig = LiveActivityRig()
    rig.activities.immediateToken = LiveActivityRig.token
    _ = await rig.controller.follow(WriteFixtures.alert(), silences: [], on: LiveActivityRig.server)
    await rig.controller.acknowledgeFromActivity(Self.ref, receivedAt: .now)
    #expect(rig.writes.performed.first?.target.alertName == "ExampleHostDown")
  }

  struct AckOutcomeRow: Sendable, CustomTestStringConvertible {
    let name: String
    let outcome: WriteOutcome
    let posts: Bool
    var testDescription: String { name }
  }

  nonisolated static let ackOutcomeRows: [AckOutcomeRow] = [
    AckOutcomeRow(name: "applied", outcome: .applied(nil), posts: true),
    AckOutcomeRow(name: "alreadyInFlight", outcome: .alreadyInFlight, posts: false),
    AckOutcomeRow(name: "timedOut", outcome: .timedOut, posts: true),
    AckOutcomeRow(name: "unreachable", outcome: .unreachable, posts: true),
    AckOutcomeRow(name: "refused server", outcome: .refused(.server(.deviceUnauthorized)), posts: true),
    AckOutcomeRow(name: "refused crossOrigin", outcome: .refused(.crossOrigin), posts: true),
    AckOutcomeRow(name: "refused proxy", outcome: .refused(.proxy), posts: true),
    AckOutcomeRow(name: "notPermitted", outcome: .notPermitted(.pushOff), posts: true),
  ]

  @Test(arguments: ackOutcomeRows)
  func ackPostsNoticeForEveryOutcomeButAlreadyInFlight(_ row: AckOutcomeRow) async {
    let rig = LiveActivityRig()
    rig.writes.outcome = row.outcome
    await rig.controller.acknowledgeFromActivity(Self.ref, receivedAt: .now)
    if row.posts {
      #expect(rig.notices.outcomes.count == 1)
      #expect(rig.notices.outcomes.first?.outcome == row.outcome)
      #expect(rig.notices.outcomes.first?.fingerprint == Self.fp)
    } else {
      #expect(rig.notices.outcomes.isEmpty)
    }
  }

  @Test func appliedWithSnapshotUpdatesContentFromReRead() async throws {
    let rig = LiveActivityRig()
    rig.activities.immediateToken = LiveActivityRig.token
    _ = await rig.controller.follow(WriteFixtures.alert(), silences: [], on: LiveActivityRig.server)
    let activity = try #require(rig.activities.requested.first)
    rig.advanceWall(by: 60)
    let reRead = WriteFixtures.alert(ackBy: "Example Operator")
    rig.writes.outcome = .applied(AlertSnapshotAfterWrite(alert: reRead, silences: [], readAt: rig.now))
    await rig.controller.acknowledgeFromActivity(Self.ref, receivedAt: .now)
    let update = try #require(activity.updates.last)
    #expect(activity.updates.count == 1)
    #expect(update.state == AlertActivityStateBuilder.state(for: reRead, silences: []))
    #expect(update.state.status == .known(.acknowledged))
    #expect(update.state.ackBy == "Example Operator")
    #expect(update.staleDate == rig.now.addingTimeInterval(15 * 60))
  }

  @Test func appliedWithoutAlertLeavesContent() async throws {
    let rig = LiveActivityRig()
    rig.activities.immediateToken = LiveActivityRig.token
    _ = await rig.controller.follow(WriteFixtures.alert(), silences: [], on: LiveActivityRig.server)
    let activity = try #require(rig.activities.requested.first)
    rig.writes.outcome = .applied(AlertSnapshotAfterWrite(alert: nil, silences: [], readAt: rig.now))
    await rig.controller.acknowledgeFromActivity(Self.ref, receivedAt: .now)
    #expect(activity.updates.isEmpty)
  }

  @Test func ackLogsOutcome() async throws {
    let start = Date()
    let rig = LiveActivityRig()
    rig.writes.outcome = .timedOut
    await rig.controller.acknowledgeFromActivity(Self.ref, receivedAt: .now)
    #expect(try await GlanceLogReader.contains("glance.la.ack fp=\(Self.fp) outcome=timedOut durationMs=",
                                               since: start))
  }
}
