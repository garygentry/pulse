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
    #expect(await rig.clock.waitPatientlyForSleepers(1))
    let activity = rig.activities.requested[0]
    activity.emitToken(Data([0xAB, 0xCD] + Array(repeating: 0, count: 30)))
    #expect(await task.value == .following)
    #expect(rig.transport.followCalls.first?.token == "abcd" + String(repeating: "0", count: 60))
  }

  // MARK: Failures

  @Test func tokenTimeoutEndsImmediatelyWithoutPut() async {
    let rig = LiveActivityRig()
    let task = Task { await rig.controller.follow(WriteFixtures.alert(), silences: [], on: LiveActivityRig.server) }
    #expect(await rig.clock.waitPatientlyForSleepers(1))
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
    #expect(await rig.clock.waitPatientlyForSleepers(1))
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

  // MARK: Limit prompt

  nonisolated static let limitRefusal = pulseServer(409, .invalidRequest, reason: "follow-limit")
  nonisolated static let fps = ["000000000000000a", "000000000000000b", "000000000000000c"]
  nonisolated static let fourth = "000000000000000d"

  /// Follows `fps` one after another, advancing the wall clock so they are ordered.
  static func followThree(_ rig: LiveActivityRig, fingerprints: [String] = fps) async {
    rig.activities.immediateToken = LiveActivityRig.token
    for fp in fingerprints {
      #expect(await rig.controller.follow(WriteFixtures.alert(fp), silences: [], on: LiveActivityRig.server)
        == .following)
      rig.advanceWall(by: 10)
    }
  }

  @Test func followLimitRefusalPromptsWithLocalCandidatesOldestFirst() async throws {
    let rig = LiveActivityRig()
    await Self.followThree(rig, fingerprints: Array(Self.fps.prefix(2)))
    rig.activities.immediateToken = Data(repeating: 0x0E, count: 32)
    rig.transport.scriptFollow(.failure(Self.limitRefusal))
    #expect(await rig.controller.follow(WriteFixtures.alert(Self.fourth), silences: [], on: LiveActivityRig.server)
      == .needsChoice)
    let prompt = try #require(rig.controller.limitPrompt)
    #expect(prompt.pendingFingerprint == Self.fourth)
    #expect(prompt.pendingName == "ExampleHostDown")
    #expect(prompt.candidates.map(\.fingerprint) == Array(Self.fps.prefix(2)))
    // The requested activity stays alive while the operator chooses; nothing is recorded as a failure.
    let pending = try #require(rig.activities.requested.last)
    #expect(pending.ends.isEmpty)
    #expect(rig.controller.failures.isEmpty)
    // Another follow is busy while the prompt is up.
    #expect(await rig.controller.follow(WriteFixtures.alert("000000000000000f"), silences: [],
                                        on: LiveActivityRig.server) == .busy)
  }

  @Test func replaceEndsAndDeletesTheChosenFollowAndRetriesWithTheSameToken() async throws {
    let rig = LiveActivityRig()
    await Self.followThree(rig, fingerprints: Array(Self.fps.prefix(2)))
    let victim = try #require(rig.activities.requested.first)
    rig.activities.immediateToken = Data(repeating: 0x0E, count: 32)
    rig.transport.scriptFollow(.failure(Self.limitRefusal))
    _ = await rig.controller.follow(WriteFixtures.alert(Self.fourth), silences: [], on: LiveActivityRig.server)
    let requestsBefore = rig.activities.requests.count
    let pending = try #require(rig.activities.requested.last)

    let result = await rig.controller.resolveLimitPrompt(.replace(fingerprint: Self.fps[0]))
    #expect(result == .following)
    #expect(rig.controller.limitPrompt == nil)
    #expect(victim.ends.map(\.policy) == [.immediate])
    let victimEnd = try #require(victim.ends.first?.content)
    #expect(victimEnd.staleDate.map { $0 <= rig.now } == true)
    #expect(rig.transport.unfollowCalls == [Self.fps[0]])
    // No new activity: the pending one is registered with the SAME token.
    #expect(rig.activities.requests.count == requestsBefore)
    let calls = rig.transport.followCalls.filter { $0.fingerprint == Self.fourth }
    #expect(calls.count == 2)
    #expect(Set(calls.map(\.token)) == [String(repeating: "0e", count: 32)])
    #expect(pending.ends.isEmpty)
    #expect(rig.controller.follows.map(\.fingerprint) == [Self.fps[1], Self.fourth])
    #expect(rig.controller.inProgress.isEmpty)
  }

  @Test func secondRefusalAfterReplaceRePrompts() async throws {
    let rig = LiveActivityRig()
    await Self.followThree(rig, fingerprints: Array(Self.fps.prefix(2)))
    rig.transport.scriptFollow(.failure(Self.limitRefusal), .failure(Self.limitRefusal))
    _ = await rig.controller.follow(WriteFixtures.alert(Self.fourth), silences: [], on: LiveActivityRig.server)
    #expect(await rig.controller.resolveLimitPrompt(.replace(fingerprint: Self.fps[0])) == .needsChoice)
    let prompt = try #require(rig.controller.limitPrompt)
    #expect(prompt.candidates.map(\.fingerprint) == [Self.fps[1]])
  }

  @Test func cancelEndsThePendingActivityWithoutDeleteOrFailure() async throws {
    let rig = LiveActivityRig()
    await Self.followThree(rig, fingerprints: Array(Self.fps.prefix(2)))
    rig.transport.scriptFollow(.failure(Self.limitRefusal))
    _ = await rig.controller.follow(WriteFixtures.alert(Self.fourth), silences: [], on: LiveActivityRig.server)
    let pending = try #require(rig.activities.requested.last)

    #expect(await rig.controller.resolveLimitPrompt(.cancel) == .failed(.followLimit))
    #expect(pending.ends.map(\.policy) == [.immediate])
    #expect(rig.transport.unfollowCalls.isEmpty)
    #expect(rig.controller.failures.isEmpty)
    #expect(rig.controller.limitPrompt == nil)
    #expect(rig.controller.follows.map(\.fingerprint) == Array(Self.fps.prefix(2)))
    #expect(await rig.controller.resolveLimitPrompt(.cancel) == .busy)
  }

  @Test func threeLocalFollowsPromptBeforeAnyRequest() async throws {
    let rig = LiveActivityRig()
    await Self.followThree(rig)
    let requests = rig.activities.requests.count
    let puts = rig.transport.followCalls.count

    #expect(await rig.controller.follow(WriteFixtures.alert(Self.fourth), silences: [], on: LiveActivityRig.server)
      == .needsChoice)
    #expect(rig.activities.requests.count == requests)
    #expect(rig.transport.followCalls.count == puts)
    let prompt = try #require(rig.controller.limitPrompt)
    #expect(prompt.candidates.map(\.fingerprint) == Self.fps)

    // Replacing runs the flow from the request.
    #expect(await rig.controller.resolveLimitPrompt(.replace(fingerprint: Self.fps[1])) == .following)
    #expect(rig.activities.requests.count == requests + 1)
    #expect(rig.transport.unfollowCalls == [Self.fps[1]])
    #expect(rig.controller.follows.map(\.fingerprint) == [Self.fps[0], Self.fps[2], Self.fourth])
  }

  @Test func threeLocalFollowsCancelEndsNothing() async {
    let rig = LiveActivityRig()
    await Self.followThree(rig)
    _ = await rig.controller.follow(WriteFixtures.alert(Self.fourth), silences: [], on: LiveActivityRig.server)
    #expect(await rig.controller.resolveLimitPrompt(.cancel) == .failed(.followLimit))
    #expect(rig.activities.requested.allSatisfy { $0.ends.isEmpty })
    #expect(rig.transport.unfollowCalls.isEmpty)
  }

  @Test func emptyCandidatesRetryFailedDeletesThenThePutOnceThenFail() async throws {
    let rig = LiveActivityRig()
    // A follow whose DELETE fails is remembered.
    await Self.followThree(rig, fingerprints: [Self.fps[0]])
    rig.transport.scriptUnfollow(.failure(.timeout))
    await rig.controller.unfollow(fingerprint: Self.fps[0], on: LiveActivityRig.server)
    #expect(rig.controller.follows.isEmpty)
    #expect(rig.controller.failedDeletes == [Self.fps[0]])

    rig.transport.scriptFollow(.failure(Self.limitRefusal), .failure(Self.limitRefusal))
    let result = await rig.controller.follow(WriteFixtures.alert(Self.fourth), silences: [], on: LiveActivityRig.server)
    #expect(result == .failed(.followLimit))
    #expect(rig.controller.limitPrompt == nil)
    #expect(rig.transport.unfollowCalls == [Self.fps[0], Self.fps[0]])
    #expect(rig.transport.followCalls.filter { $0.fingerprint == Self.fourth }.count == 2)
    #expect(rig.controller.failedDeletes.isEmpty)
    #expect(rig.activities.requested.last?.ends.map(\.policy) == [.immediate])
    #expect(rig.controller.failures[Self.fourth] == .followLimit)
  }

  @Test func emptyCandidatesRetrySucceeds() async {
    let rig = LiveActivityRig()
    rig.activities.immediateToken = LiveActivityRig.token
    rig.transport.scriptFollow(.failure(Self.limitRefusal))
    #expect(await rig.controller.follow(WriteFixtures.alert(), silences: [], on: LiveActivityRig.server) == .following)
    #expect(rig.transport.followCalls.count == 2)
  }

  // MARK: Unfollow

  @Test func unfollowEndsImmediatelyAndDeletes() async throws {
    let rig = LiveActivityRig()
    rig.activities.immediateToken = LiveActivityRig.token
    _ = await rig.controller.follow(WriteFixtures.alert(), silences: [], on: LiveActivityRig.server)
    let activity = rig.activities.requested[0]
    rig.advanceWall(by: 30)

    await rig.controller.unfollow(fingerprint: Self.fp, on: LiveActivityRig.server)
    #expect(activity.ends.map(\.policy) == [.immediate])
    let content = try #require(activity.ends.first?.content)
    #expect(content.staleDate == rig.now)
    #expect(rig.transport.unfollowCalls == [Self.fp])
    #expect(rig.controller.follows.isEmpty)
    #expect(rig.sink.published.last == [])
    #expect(rig.controller.inProgress.isEmpty)

    // The system then reports the end: already handled, so no second DELETE.
    activity.emitPhase(.ended)
    await rig.settle()
    #expect(rig.transport.unfollowCalls == [Self.fp])
  }

  @Test func unfollowDeleteFailureIsToleratedAndRemembered() async {
    let rig = LiveActivityRig()
    rig.activities.immediateToken = LiveActivityRig.token
    _ = await rig.controller.follow(WriteFixtures.alert(), silences: [], on: LiveActivityRig.server)
    rig.transport.scriptUnfollow(.failure(.unreachable(.refused)))
    await rig.controller.unfollow(fingerprint: Self.fp, on: LiveActivityRig.server)
    #expect(rig.controller.follows.isEmpty)
    #expect(rig.sink.published.last == [])
    #expect(rig.controller.failedDeletes == [Self.fp])
    #expect(rig.controller.availability(for: WriteFixtures.alert(), on: LiveActivityRig.server) == .available)
  }

  @Test func unfollowWithoutCredentialSkipsDelete() async {
    let rig = LiveActivityRig()
    rig.activities.immediateToken = LiveActivityRig.token
    _ = await rig.controller.follow(WriteFixtures.alert(), silences: [], on: LiveActivityRig.server)
    rig.credentialValue = nil
    await rig.controller.unfollow(fingerprint: Self.fp, on: LiveActivityRig.server)
    #expect(rig.controller.follows.isEmpty)
    #expect(rig.transport.unfollowCalls.isEmpty)
    #expect(rig.activities.requested[0].ends.map(\.policy) == [.immediate])
  }

  // MARK: External end

  @Test func externalEndWithResolvedContentSendsNoDelete() async {
    let rig = LiveActivityRig()
    rig.activities.immediateToken = LiveActivityRig.token
    _ = await rig.controller.follow(WriteFixtures.alert(), silences: [], on: LiveActivityRig.server)
    let activity = rig.activities.requested[0]
    var resolved = activity.content.state
    resolved.status = .known(.resolved)
    activity.emitContent(ActivityContent(state: resolved, staleDate: nil))
    await rig.settle()
    activity.emitPhase(.ended)
    await rig.settle()
    #expect(rig.controller.follows.isEmpty)
    #expect(rig.sink.published.last == [])
    #expect(rig.transport.unfollowCalls.isEmpty)
    #expect(activity.ends.isEmpty)
  }

  @Test func externalDismissSendsDelete() async {
    let rig = LiveActivityRig()
    rig.activities.immediateToken = LiveActivityRig.token
    _ = await rig.controller.follow(WriteFixtures.alert(), silences: [], on: LiveActivityRig.server)
    let activity = rig.activities.requested[0]
    activity.emitPhase(.dismissed)
    await rig.settle()
    #expect(rig.controller.follows.isEmpty)
    #expect(rig.sink.published.last == [])
    #expect(rig.transport.unfollowCalls == [Self.fp])
    // A second end report does nothing.
    activity.emitPhase(.ended)
    await rig.settle()
    #expect(rig.transport.unfollowCalls == [Self.fp])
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

  // MARK: A follow the server still holds

  /// Dismissing one of three frees its place, so the next follow needs no choice.
  @Test func dismissedFollowFreesItsPlace() async {
    let rig = LiveActivityRig()
    await Self.followThree(rig)
    rig.activities.requested[2].emitPhase(.dismissed)
    await rig.settle()
    #expect(rig.transport.unfollowCalls == [Self.fps[2]])
    #expect(rig.controller.failedDeletes.isEmpty)
    #expect(await rig.controller.follow(WriteFixtures.alert(Self.fourth), silences: [], on: LiveActivityRig.server)
      == .following)
  }

  /// When that DELETE failed, it is tried again before the operator is asked to give up another follow.
  @Test func limitRefusalRetriesFailedDeletesBeforePrompting() async {
    let rig = LiveActivityRig()
    await Self.followThree(rig)
    rig.transport.scriptUnfollow(.failure(.unreachable(.refused)))
    rig.activities.requested[2].emitPhase(.dismissed)
    await rig.settle()
    #expect(rig.controller.failedDeletes == [Self.fps[2]])
    rig.transport.scriptFollow(.failure(Self.limitRefusal))
    #expect(await rig.controller.follow(WriteFixtures.alert(Self.fourth), silences: [], on: LiveActivityRig.server)
      == .following)
    #expect(rig.controller.limitPrompt == nil)
    #expect(rig.transport.unfollowCalls == [Self.fps[2], Self.fps[2]])
  }

  /// An alert followed again after its DELETE failed is live: the retry deletes only what is still dropped.
  @Test func limitRefusalKeepsAFollowThatWasFollowedAgain() async {
    let rig = LiveActivityRig()
    await Self.followThree(rig)
    let offline = Result<Void, PulseError>.failure(.unreachable(.refused))
    rig.transport.scriptUnfollow(offline, offline)
    await rig.controller.unfollow(fingerprint: Self.fps[0], on: LiveActivityRig.server)
    await rig.controller.unfollow(fingerprint: Self.fps[1], on: LiveActivityRig.server)
    #expect(rig.controller.failedDeletes == [Self.fps[0], Self.fps[1]])
    #expect(await rig.controller.follow(WriteFixtures.alert(Self.fps[0]), silences: [], on: LiveActivityRig.server)
      == .following)
    #expect(rig.controller.failedDeletes == [Self.fps[1]])
    rig.transport.scriptFollow(.failure(Self.limitRefusal))
    #expect(await rig.controller.follow(WriteFixtures.alert(Self.fourth), silences: [], on: LiveActivityRig.server)
      == .following)
    #expect(rig.transport.unfollowCalls == [Self.fps[0], Self.fps[1], Self.fps[1]])
  }

  @Test func rotationRefusedAsUnpairedStillPublishesAndReports() async {
    let rig = LiveActivityRig()
    rig.activities.immediateToken = LiveActivityRig.token
    _ = await rig.controller.follow(WriteFixtures.alert(), silences: [], on: LiveActivityRig.server)
    rig.transport.scriptFollow(.failure(Self.pulseServer(401, .unauthorized)))
    rig.activities.requested[0].emitToken(Data(repeating: 1, count: 32))
    await rig.settle()
    #expect(rig.controller.follows.isEmpty)
    #expect(rig.sink.published.last == [])
    #expect(rig.notices.problems.map(\.failure) == [.unpaired])
  }
}
