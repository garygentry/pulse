import ActivityKit
import Foundation
import GlanceCore
import GlanceWidgetsUI
import PulseKit
import Testing
@testable import Glance

/// The Debug-only local push of `LiveActivityController.debugApply(state:event:)`, over fakes.
@MainActor
@Suite struct LiveActivityControllerDebugTests {
  static func state(_ status: AlertActivityStatus) -> AlertActivityState {
    var state = AlertActivityStateBuilder.state(for: WriteFixtures.alert("000000000000000a"), silences: [])
    state.status = .known(status)
    if status == .acknowledged {
      state.ackBy = "Example Operator"
      state.ackAt = "2026-01-01T00:00:00.000Z"
    }
    return state
  }

  @Test func updateReplacesEveryTrackedActivityWithStaleDateNowPlus15Minutes() async throws {
    let rig = LiveActivityRig()
    await LiveActivityControllerLifecycleTests.startAndFollow(rig)
    rig.activities.requested[1].emitPhase(.stale)
    await rig.settle()
    let now = rig.now
    let state = Self.state(.acknowledged)

    let count = await rig.controller.debugApply(state: state, event: .update)

    #expect(count == 2)
    for activity in rig.activities.requested {
      let update = try #require(activity.updates.last)
      #expect(activity.updates.count == 1)
      #expect(update.state == state)
      #expect(update.staleDate == now.addingTimeInterval(900))
      #expect(activity.ends.isEmpty)
    }
  }

  @Test func endEndsEveryTrackedActivityWithDismissalAfterNowPlus15Minutes() async throws {
    let rig = LiveActivityRig()
    await LiveActivityControllerLifecycleTests.startAndFollow(rig)
    let now = rig.now
    let state = Self.state(.resolved)

    let count = await rig.controller.debugApply(state: state, event: .end)

    #expect(count == 2)
    for activity in rig.activities.requested {
      let end = try #require(activity.ends.first)
      #expect(activity.ends.count == 1)
      #expect(end.content?.state == state)
      #expect(end.content?.staleDate == now.addingTimeInterval(900))
      #expect(end.policy == .after(now.addingTimeInterval(GlanceTiming.liveActivityDismissAfter.timeInterval)))
      #expect(end.policy == .after(now.addingTimeInterval(900)))
    }
  }

  @Test func pastStaleDatePassesThroughAndFutureOneIsReplaced() async throws {
    let rig = LiveActivityRig()
    await LiveActivityControllerLifecycleTests.startAndFollow(rig)
    let past = rig.now.addingTimeInterval(-60)
    #expect(await rig.controller.debugApply(state: Self.state(.firing), event: .update, staleDate: past) == 2)
    #expect(rig.activities.requested[0].updates.last?.staleDate == past)
    let future = rig.now.addingTimeInterval(3600)
    #expect(await rig.controller.debugApply(state: Self.state(.firing), event: .update, staleDate: future) == 2)
    #expect(rig.activities.requested[0].updates.last?.staleDate == rig.now.addingTimeInterval(900))
  }

  @Test func noTrackedActivityReturnsZero() async {
    let rig = LiveActivityRig()
    await rig.controller.start()
    #expect(await rig.controller.debugApply(state: Self.state(.firing), event: .update) == 0)
    #expect(await rig.controller.debugApply(state: Self.state(.resolved), event: .end) == 0)
  }

  @Test func endedActivitiesAreSkipped() async {
    let rig = LiveActivityRig()
    await LiveActivityControllerLifecycleTests.startAndFollow(rig)
    rig.activities.requested[0].phase = .ended
    #expect(await rig.controller.debugApply(state: Self.state(.firing), event: .update) == 1)
    #expect(rig.activities.requested[0].updates.isEmpty)
  }
}

private extension Duration {
  var timeInterval: TimeInterval {
    let parts = components
    return TimeInterval(parts.seconds) + TimeInterval(parts.attoseconds) / 1e18
  }
}
