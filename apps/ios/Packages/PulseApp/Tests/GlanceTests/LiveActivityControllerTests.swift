import ActivityKit
import ConnectionStore
import Foundation
import GlanceCore
import GlanceWidgetsUI
import PulseKit
import PulseTestSupport
import Testing
@testable import Glance

/// The follow flow, tracking and availability of `LiveActivityController`, over fakes.
@MainActor
@Suite struct LiveActivityControllerTests {
  nonisolated static let fp = WriteFixtures.fingerprint
  nonisolated static let zeroHex = String(repeating: "0", count: 64)

  nonisolated static func pulseServer(_ status: Int, _ code: APIErrorCode, reason: String? = nil) -> PulseError {
    .server(status: status, code: .known(code), message: "m", retryAfter: nil, reason: reason)
  }

  // MARK: Availability

  struct AvailabilityRow: Sendable, CustomTestStringConvertible {
    let name: String
    var pushServer: ServerID? = LiveActivityRig.server
    var capabilities: [ServerCapability] = [KnownCapability.liveActivity]
    var enabled = true
    var following = false
    var inProgress = false
    var active = true
    let expected: FollowAvailability
    var testDescription: String { name }
  }

  nonisolated static let availabilityRows: [AvailabilityRow] = [
    AvailabilityRow(name: "1 following wins over everything", pushServer: nil, capabilities: [], enabled: false,
                    following: true, inProgress: true, active: false, expected: .following),
    AvailabilityRow(name: "2 in progress", pushServer: nil, capabilities: [], enabled: false, inProgress: true,
                    active: false, expected: .inProgress),
    AvailabilityRow(name: "3 push off", pushServer: nil, capabilities: [], enabled: false, active: false,
                    expected: .notPushServer),
    AvailabilityRow(name: "3 other push server", pushServer: LiveActivityRig.otherServer, capabilities: [],
                    expected: .notPushServer),
    AvailabilityRow(name: "4 no live-activity", capabilities: ["push", "writes"], enabled: false, active: false,
                    expected: .unsupported),
    AvailabilityRow(name: "5 activities off", enabled: false, active: false, expected: .activitiesDisabled),
    AvailabilityRow(name: "6 alert not active", active: false, expected: .alertNotActive),
    AvailabilityRow(name: "available", expected: .available),
  ]

  @Test(arguments: availabilityRows)
  func availabilityFirstMatchWins(_ row: AvailabilityRow) {
    #expect(FollowAvailability.decide(server: LiveActivityRig.server, pushServer: row.pushServer,
                                      capabilities: row.capabilities, activitiesEnabled: row.enabled,
                                      isFollowing: row.following, inProgress: row.inProgress,
                                      alertActive: row.active) == row.expected)
  }

  @Test func controllerAvailabilityUsesItsState() async {
    let rig = LiveActivityRig()
    let alert = WriteFixtures.alert()
    #expect(rig.controller.availability(for: alert, on: LiveActivityRig.server) == .available)
    #expect(rig.controller.availability(for: alert, on: LiveActivityRig.otherServer) == .notPushServer)
    rig.activities.immediateToken = LiveActivityRig.token
    _ = await rig.controller.follow(alert, silences: [], on: LiveActivityRig.server)
    #expect(rig.controller.availability(for: alert, on: LiveActivityRig.server) == .following)
  }

  // MARK: Happy path

  @Test func happyPath() async throws {
    let rig = LiveActivityRig()
    rig.activities.immediateToken = LiveActivityRig.token
    let alert = WriteFixtures.alert()
    let result = await rig.controller.follow(alert, silences: [], on: LiveActivityRig.server)
    #expect(result == .following)

    // Request: builder content, stale 15 min from now, critical relevance.
    let request = try #require(rig.activities.requests.first)
    #expect(rig.activities.requests.count == 1)
    #expect(request.attributes == AlertActivityAttributes(server: LiveActivityRig.serverKey, fingerprint: Self.fp))
    #expect(request.content.state == AlertActivityStateBuilder.state(for: alert, silences: []))
    #expect(request.content.staleDate == LiveActivityRig.base.addingTimeInterval(15 * 60))
    #expect(request.content.relevanceScore == 100)

    // PUT: lowercase hex token and startedAt.
    #expect(rig.transport.followCalls == [
      .init(fingerprint: Self.fp, token: Self.zeroHex, startedAt: LiveActivityRig.base),
    ])

    // Mirror: one follow, no token anywhere.
    let published = try #require(rig.sink.published.last)
    #expect(published == [MirroredFollow(server: LiveActivityRig.serverKey, fingerprint: Self.fp,
                                         activityID: "activity-1", startedAt: LiveActivityRig.base,
                                         lastUpdateAt: nil)])
    let json = try #require(String(data: JSONEncoder().encode(published), encoding: .utf8))
    #expect(!json.lowercased().contains("token"))
    #expect(!json.contains(Self.zeroHex))

    #expect(rig.controller.follows.map(\.fingerprint) == [Self.fp])
    #expect(rig.controller.failures.isEmpty)
    #expect(rig.controller.inProgress.isEmpty)
  }

  @Test func tokenFromStreamIsUsed() async {
    let rig = LiveActivityRig()
    let task = Task { await rig.controller.follow(WriteFixtures.alert(), silences: [], on: LiveActivityRig.server) }
    #expect(await rig.clock.waitForSleepers(1))
    let activity = rig.activities.requested[0]
    activity.emitToken(Data([0xAB, 0xCD] + Array(repeating: 0, count: 30)))
    #expect(await task.value == .following)
    #expect(rig.transport.followCalls.first?.token == "abcd" + String(repeating: "0", count: 60))
  }

  // MARK: Failures

  @Test func tokenTimeoutEndsImmediatelyWithoutPut() async {
    let rig = LiveActivityRig()
    let task = Task { await rig.controller.follow(WriteFixtures.alert(), silences: [], on: LiveActivityRig.server) }
    #expect(await rig.clock.waitForSleepers(1))
    await rig.clock.advance(by: LiveActivityTiming.tokenWait)
    #expect(await task.value == .failed(.noToken))
    let activity = rig.activities.requested[0]
    #expect(activity.ends.count == 1)
    #expect(activity.ends.first?.policy == .immediate)
    #expect(rig.transport.followCalls.isEmpty)
    #expect(rig.transport.unfollowCalls.isEmpty)
    #expect(rig.controller.failures[Self.fp] == .noToken)
    #expect(rig.controller.follows.isEmpty)
  }

  @Test(arguments: [
    (pulseServer(404, .apiNotFound, reason: "alert-not-found"), FollowFailure.alertGone, false),
    (pulseServer(401, .unauthorized), FollowFailure.unpaired, false),
    (pulseServer(503, .pushUnavailable), FollowFailure.unavailable, false),
    (PulseError.timeout, FollowFailure.timedOut, true),
    (pulseServer(500, .internalError), FollowFailure.server, true),
    (PulseError.unreachable(.refused), FollowFailure.unreachable, true),
  ])
  func nonLimitFailureEndsAndSetsFailures(_ error: PulseError, _ expected: FollowFailure, _ deletes: Bool) async {
    let rig = LiveActivityRig()
    rig.activities.immediateToken = LiveActivityRig.token
    rig.transport.scriptFollow(.failure(error))
    let result = await rig.controller.follow(WriteFixtures.alert(), silences: [], on: LiveActivityRig.server)
    #expect(result == .failed(expected))
    let activity = rig.activities.requested[0]
    #expect(activity.ends.map(\.policy) == [.immediate])
    #expect(rig.controller.failures[Self.fp] == expected)
    #expect(rig.controller.follows.isEmpty)
    #expect(rig.transport.unfollowCalls == (deletes ? [Self.fp] : []))
    #expect(rig.sink.published.isEmpty)
  }

  /// Until the picker lands, a limit refusal ends the activity like any other failure.
  @Test func followLimitCurrentlyFails() async {
    let rig = LiveActivityRig()
    rig.activities.immediateToken = LiveActivityRig.token
    rig.transport.scriptFollow(.failure(Self.pulseServer(409, .invalidRequest, reason: "follow-limit")))
    let result = await rig.controller.follow(WriteFixtures.alert(), silences: [], on: LiveActivityRig.server)
    #expect(result == .failed(.followLimit))
    #expect(rig.activities.requested[0].ends.map(\.policy) == [.immediate])
  }

  @Test func requestErrorFails() async {
    let rig = LiveActivityRig()
    rig.activities.requestError = ActivityAuthorizationError.denied
    let result = await rig.controller.follow(WriteFixtures.alert(), silences: [], on: LiveActivityRig.server)
    #expect(result == .failed(.activitiesDisabled))
    #expect(rig.transport.followCalls.isEmpty)
  }

  @Test func noCredentialIsNotPushServer() async {
    let rig = LiveActivityRig()
    rig.activities.immediateToken = LiveActivityRig.token
    rig.credentialValue = nil
    let result = await rig.controller.follow(WriteFixtures.alert(), silences: [], on: LiveActivityRig.server)
    #expect(result == .failed(.notPushServer))
    #expect(rig.activities.requested[0].ends.map(\.policy) == [.immediate])
    #expect(rig.transport.followCalls.isEmpty)
  }

  @Test func unavailableRowsNeverRequest() async {
    let rig = LiveActivityRig()
    rig.capabilities = ["push"]
    #expect(await rig.controller.follow(WriteFixtures.alert(), silences: [], on: LiveActivityRig.server)
      == .failed(.unavailable))
    #expect(await rig.controller.follow(WriteFixtures.alert(), silences: [], on: LiveActivityRig.otherServer)
      == .failed(.notPushServer))
    #expect(rig.activities.requests.isEmpty)
  }

  @Test func busyWhileInProgress() async {
    let rig = LiveActivityRig()
    let alert = WriteFixtures.alert()
    let first = Task { await rig.controller.follow(alert, silences: [], on: LiveActivityRig.server) }
    #expect(await rig.clock.waitForSleepers(1))
    #expect(rig.controller.inProgress == [Self.fp])
    #expect(rig.controller.availability(for: alert, on: LiveActivityRig.server) == .inProgress)
    #expect(await rig.controller.follow(alert, silences: [], on: LiveActivityRig.server) == .busy)
    rig.activities.requested[0].emitToken(LiveActivityRig.token)
    #expect(await first.value == .following)
    #expect(rig.activities.requests.count == 1)
    #expect(rig.controller.inProgress.isEmpty)
  }

  // MARK: Tracking

  @Test func tokenRotationReputsWithOriginalStartedAt() async {
    let rig = LiveActivityRig()
    rig.activities.immediateToken = LiveActivityRig.token
    _ = await rig.controller.follow(WriteFixtures.alert(), silences: [], on: LiveActivityRig.server)
    let activity = rig.activities.requested[0]
    rig.advanceWall(by: 600)

    activity.emitToken(Data(repeating: 0x01, count: 32))
    await rig.settle()
    #expect(rig.transport.followCalls.count == 2)
    #expect(rig.transport.followCalls.last == .init(fingerprint: Self.fp, token: String(repeating: "01", count: 32),
                                                    startedAt: LiveActivityRig.base))

    // The same token again: no PUT.
    activity.emitToken(Data(repeating: 0x01, count: 32))
    await rig.settle()
    #expect(rig.transport.followCalls.count == 2)
  }

  @Test func rotationRefusedAsAlertGoneEndsAndDrops() async {
    let rig = LiveActivityRig()
    rig.activities.immediateToken = LiveActivityRig.token
    _ = await rig.controller.follow(WriteFixtures.alert(), silences: [], on: LiveActivityRig.server)
    rig.transport.scriptFollow(.failure(Self.pulseServer(404, .apiNotFound, reason: "alert-not-found")))
    let activity = rig.activities.requested[0]
    activity.emitToken(Data(repeating: 0x02, count: 32))
    await rig.settle()
    #expect(activity.ends.map(\.policy) == [.immediate])
    #expect(rig.controller.follows.isEmpty)
    #expect(rig.notices.problems.map(\.failure) == [.alertGone])
    #expect(rig.sink.published.last == [])
  }

  @Test func rotationTransientFailureKeepsFollow() async {
    let rig = LiveActivityRig()
    rig.activities.immediateToken = LiveActivityRig.token
    _ = await rig.controller.follow(WriteFixtures.alert(), silences: [], on: LiveActivityRig.server)
    rig.transport.scriptFollow(.failure(.timeout))
    let activity = rig.activities.requested[0]
    activity.emitToken(Data(repeating: 0x03, count: 32))
    await rig.settle()
    #expect(rig.controller.follows.count == 1)
    #expect(activity.ends.isEmpty)
    // Not recorded as sent: the same token retries.
    activity.emitToken(Data(repeating: 0x03, count: 32))
    await rig.settle()
    #expect(rig.transport.followCalls.count == 3)
  }

  @Test func contentUpdateSetsLastUpdateAtAndRepublishes() async throws {
    let rig = LiveActivityRig()
    rig.activities.immediateToken = LiveActivityRig.token
    _ = await rig.controller.follow(WriteFixtures.alert(), silences: [], on: LiveActivityRig.server)
    let publishes = rig.sink.published.count
    let activity = rig.activities.requested[0]
    rig.advanceWall(by: 60)
    let acked = AlertActivityStateBuilder.state(for: WriteFixtures.alert(ackBy: "Example Operator"), silences: [])
    activity.emitContent(ActivityContent(state: acked, staleDate: rig.now.addingTimeInterval(900)))
    await rig.settle()

    let entry = try #require(rig.controller.follows.first)
    #expect(entry.lastUpdateAt == LiveActivityRig.base.addingTimeInterval(60))
    #expect(entry.state == acked)
    #expect(entry.isStale == false)
    #expect(rig.sink.published.count == publishes + 1)
    #expect(rig.sink.published.last?.first?.lastUpdateAt == LiveActivityRig.base.addingTimeInterval(60))
  }

  @Test func stalePhaseMarksEntry() async {
    let rig = LiveActivityRig()
    rig.activities.immediateToken = LiveActivityRig.token
    _ = await rig.controller.follow(WriteFixtures.alert(), silences: [], on: LiveActivityRig.server)
    rig.activities.requested[0].emitPhase(.stale)
    await rig.settle()
    #expect(rig.controller.follows.first?.isStale == true)
  }

  // MARK: Hex

  @Test func hexIsLowercaseNibbles() {
    #expect(LiveActivityController.hex(Data([0x00, 0x0F, 0xA5, 0xFF])) == "000fa5ff")
    #expect(LiveActivityController.hex(Data(repeating: 0xAB, count: 100)) == String(repeating: "ab", count: 100))
  }

  @Test func hexRejectsEmptyOddAndTooLong() {
    #expect(LiveActivityController.hex(Data()) == nil)
    #expect(LiveActivityController.hex(Data(repeating: 0, count: 101)) == nil) // 202 characters
    #expect(LiveActivityController.checkedToken("abc") == nil)
    #expect(LiveActivityController.checkedToken("") == nil)
    #expect(LiveActivityController.checkedToken(String(repeating: "a", count: 201)) == nil)
    #expect(LiveActivityController.checkedToken(String(repeating: "a", count: 200)) != nil)
  }
}
