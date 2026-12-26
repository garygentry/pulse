@testable import ConnectionStore
import ActivityKit
import Foundation
import GlanceCore
import GlanceWidgetsUI
import NotificationsCore
import PulseKit
import PulseTestSupport
import Testing
@testable import Glance
@testable import Notifications

@MainActor
@Suite("GlanceModule install", .timeLimit(.minutes(1)))
struct GlanceModuleInstallTests {
  @Test("Install writes nothing before start(); start() publishes the mirror")
  func noWriteBeforeStart() async throws {
    let h = try GlanceHarness()
    await h.startStore()
    let glance = h.install()
    // Longer than the mirror debounce: nothing observes or writes until start().
    try await Task.sleep(for: .milliseconds(600))
    await h.settle()
    #expect(h.files().isEmpty)
    #expect(glance.mirror.lastPublished == nil)

    await glance.start()
    #expect(h.exists(GroupPaths.mirror))
    let mirror = try #require(h.fileMirror())
    #expect(Set(mirror.servers.map(\.id)) == [GlanceServerKey(h.homeServer), GlanceServerKey(h.lab)])
  }

  @Test("The credential provider is installed before the store starts")
  func providerBeforeStoreStart() async throws {
    let h = try GlanceHarness()
    #expect(h.store.credentialProvider == nil)
    _ = h.install()
    #expect(!h.store.isLoaded)
    #expect(h.store.credentialProvider is HandshakeCredentialBridge)
    await h.startStore()
    #expect(h.store.credentialProvider is HandshakeCredentialBridge)
  }

  @Test("The removal participant is registered exactly once, however often start() runs")
  func participantOnce() async throws {
    let h = try GlanceHarness()
    let before = h.store.participants.count
    let glance = h.install()
    #expect(h.store.participants.count == before + 1)
    #expect(h.store.participants.filter { $0 is GlanceRemovalParticipant }.count == 1)
    await h.startStore()
    await glance.start()
    await glance.start()
    #expect(h.store.participants.filter { $0 is GlanceRemovalParticipant }.count == 1)
  }

  @Test("start() is idempotent, including concurrent calls")
  func startIdempotent() async throws {
    let h = try GlanceHarness()
    await h.startStore()
    let glance = h.install()
    async let first: Void = glance.start()
    async let second: Void = glance.start()
    _ = await (first, second)
    await glance.start()
    try await Task.sleep(for: .milliseconds(600))
    await glance.mirror.settled()
    #expect(glance.mirror.writeCount == 1)
  }

  @Test("storage reports the resolution kind and no errors when writes succeed")
  func storageOK() async throws {
    let h = try GlanceHarness()
    await h.startStore()
    let glance = h.install()
    await glance.start()
    #expect(glance.storage == .ok(resolution: "entitlement", lastMirrorError: nil, lastSnapshotError: nil))
  }

  @Test("storage reports a failed mirror write")
  func storageMirrorError() async throws {
    let h = try GlanceHarness()
    await h.startStore()
    // A regular file where the container directory should be: every write fails.
    let blocked = FileManager.default.temporaryDirectory.appending(path: "glance-blocked-\(UUID().uuidString)")
    try Data().write(to: blocked)
    defer { try? FileManager.default.removeItem(at: blocked) }
    let glance = GlanceModule.install(h.dependencies(), groupStore: GroupStore(resolution: .entitlement(blocked)))
    await glance.start()
    guard case .ok(let kind, let mirrorError, let snapshotError) = glance.storage else {
      Issue.record("expected .ok, got \(glance.storage)")
      return
    }
    #expect(kind == "entitlement")
    #expect(mirrorError != nil)
    #expect(snapshotError == nil)
  }

  @Test("Without an app-group key the storage is unavailable and nothing is written")
  func storageUnavailable() async throws {
    let h = try GlanceHarness()
    await h.startStore()
    let glance = GlanceModule.install(h.dependencies())
    #expect(glance.storage == .unavailable)
    await glance.start()
    #expect(glance.storage == .unavailable)
    #expect(glance.mirror.writeCount == 0)
  }

  @Test("Install sets the monitoring coordinator's alert-detail accessory")
  func installSetsAlertDetailAccessory() async throws {
    let h = try GlanceHarness()
    #expect(h.monitoring.alertDetailAccessory == nil)
    let glance = h.install()
    let installed = try #require(h.monitoring.alertDetailAccessory as? GlanceDetailAccessory)
    #expect(installed === glance.detailAccessory)
  }

  @Test("Install exposes the write coordinator, which sends nothing before start()")
  func installExposesWriteCoordinator() async throws {
    let h = try GlanceHarness()
    await h.startStore()
    let glance = h.install()
    #expect(glance.writes.inFlight.isEmpty)
    #expect(glance.writes.lastWrite == nil)
    #expect(glance.writes.lastRecord == nil)
    await glance.start()
    #expect(glance.writes.lastWrite == nil)
  }

  private func categoryCalls(_ h: GlanceHarness) throws -> Int {
    let center = try #require(h.notifications.platform.center as? StubNotificationCenterClient)
    return center.calls.categoryIDs.count
  }

  @Test("Install registers the action contributor, the action responder and the notice router once each")
  func installRegistersContributorResponderAndRouter() async throws {
    let h = try GlanceHarness()
    let before = try categoryCalls(h)
    let glance = h.install()
    let contributors = h.notifications.categories.contributors.compactMap { $0 as? GlanceActionContributor }
    #expect(contributors.count == 1)
    #expect(contributors.first === glance.actionContributor)
    #expect(h.notifications.actionResponders.filter { $0 is ActionResponder }.count == 1)
    #expect(h.notifications.localNoticeRouters.filter { $0 is GlanceNoticeRouter }.count == 1)
    // Registering the contributor re-sets the categories at once.
    #expect(try categoryCalls(h) == before + 1)
    // No push server yet: no actions are offered.
    #expect(glance.actionContributor.current == .none)
    #expect(glance.actionContributor.actions(for: .alertFiring).isEmpty)
  }

  @Test("A hint change updates the offer and re-applies categories only when the offer changed")
  func hintChangeUpdatesOfferAndReappliesCategoriesOnlyWhenChanged() async throws {
    let h = try GlanceHarness()
    await h.startStore()
    let glance = h.install()
    await glance.start()
    let lab = h.lab
    let base = try categoryCalls(h)

    // Unchanged state: the slot runs, the offer stays .none, nothing is re-applied.
    glance.hints.onChange?()
    #expect(glance.actionContributor.current == .none)
    #expect(try categoryCalls(h) == base)

    // Lab becomes the push server with both writes available.
    let at = Date(timeIntervalSince1970: 1_767_225_600)
    await h.store.recordHandshake(
      HandshakeRecord(outcome: .known(.compatible), contract: ContractVersion(major: 1, minor: 2),
                      capabilities: ["push", "writes"], at: at,
                      device: DeviceWriteHintRecord(ack: true, silence: true, denial: nil, at: at)), for: lab)
    h.notifications.identity.update(DeviceIdentity(
      server: lab, deviceID: DeviceID(validating: "dev_AAAAAAAAAAA")!, displayName: "iPhone", status: .on,
      environment: .sandbox, lastRefreshAt: nil))
    glance.hints.onChange?()
    #expect(glance.actionContributor.current == GlanceActionContributor.Offer(ack: true, silence: true))
    #expect(try categoryCalls(h) == base + 1)
    #expect(glance.actionContributor.actions(for: .alertFiring).map(\.identifier)
              == GlanceActionID.allCases.map(\.rawValue))

    // Same hint again (the observation may also have fired): no further re-apply.
    let afterChange = try categoryCalls(h)
    glance.hints.onChange?()
    await h.settle()
    #expect(try categoryCalls(h) == afterChange)
    #expect(afterChange == base + 1)
  }

  @Test("The hint-change slot is assigned exactly once in GlanceModule.swift")
  func onChangeSlotAssignedOnce() throws {
    let text = try SourceTree.read("Packages/PulseApp/Sources/Glance/GlanceModule.swift")
    #expect(text.components(separatedBy: "hints.onChange =").count - 1 == 1)
  }

  @Test("Install exposes the notices shared by notification actions and Live Activities")
  func installExposesNotices() async throws {
    let h = try GlanceHarness()
    let first = h.install()
    let second = try GlanceHarness().install()
    #expect(first.notices !== second.notices)
    #expect(first.notices.skippedReposts == 0)
    #expect(first.notices.failedPosts == 0)
  }

  // MARK: Live Activities

  @Test("Install fills both Live Activity intent slots")
  func installFillsIntentSlots() async throws {
    let h = try GlanceHarness()
    _ = h.install()
    #expect(GlanceIntentHandlers.acknowledge != nil)
    #expect(GlanceIntentHandlers.unfollow != nil)
  }

  @Test("start() starts the Live Activity controller once, after the mirror publisher")
  func liveActivitiesStartOnceAfterMirror() async throws {
    let h = try GlanceHarness()
    await h.startStore()
    let glance = h.install()
    #expect(glance.liveActivities.startCount == 0)
    async let first: Void = glance.start()
    async let second: Void = glance.start()
    _ = await (first, second)
    await glance.start()
    #expect(glance.liveActivities.startCount == 1)
    // The mirror was published (by the publisher started before the controller) when the controller started.
    #expect(glance.mirror.lastPublished != nil)
    let source = try SourceTree.read("Packages/PulseApp/Sources/Glance/GlanceModule.swift")
    let mirrorStart = try #require(source.range(of: "mirror.start()"))
    let laStart = try #require(source.range(of: "await liveActivities.start()"))
    #expect(mirrorStart.lowerBound < laStart.lowerBound)
  }

  @Test("Removing a server ends its Live Activities with the serverRemoved cause")
  func removalEndsActivities() async throws {
    let h = try GlanceHarness()
    await h.startStore()
    let lab = h.lab
    let fp = "0000000000000001"
    // Lab is the push server, an activity runs for one of its alerts, and the follows file knows it, so the
    // controller adopts it at start.
    h.notifications.identity.update(DeviceIdentity(
      server: lab, deviceID: DeviceID(validating: "dev_AAAAAAAAAAA")!, displayName: "iPhone", status: .on,
      environment: .sandbox, lastRefreshAt: nil))
    let state = AlertActivityState(status: .known(.firing), name: "ExampleHostDown", severity: "critical",
                                   target: nil, startsAt: "2026-01-01T00:00:00.000Z", ackBy: nil, ackAt: nil,
                                   silencedUntil: nil, resolvedAt: nil)
    let activity = FakeActivity(id: "activity-lab",
                                attributes: AlertActivityAttributes(server: GlanceServerKey(lab), fingerprint: fp),
                                content: ActivityContent(state: state, staleDate: nil))
    h.activities.running = [activity]
    try await h.groupStore.writeFollows(FollowsMirror(follows: [
      MirroredFollow(server: GlanceServerKey(lab), fingerprint: fp, activityID: "activity-lab",
                     startedAt: Date(), lastUpdateAt: nil),
    ]))
    let glance = h.install()
    await glance.start()
    #expect(glance.liveActivities.follows.map(\.fingerprint) == [fp])

    await h.store.remove(lab)

    // serverRemoved ends at once (other causes leave the stale activity up for a while).
    #expect(activity.ends.count == 1)
    #expect(activity.ends.first?.policy == .immediate)
    #expect(glance.liveActivities.follows.isEmpty)
  }

  // MARK: The offer across launches

  /// Makes Lab the saved push server with an allowing hint from its last handshake.
  private func pairLab(_ h: GlanceHarness) async throws {
    await h.startStore()
    let credential = try #require(DeviceCredential(validating: GlanceHarness.credential))
    try PairingStore(attachments: h.store.attachments).saveNewPairing(
      credential: credential,
      record: .fresh(deviceID: DeviceID(validating: "dev_AAAAAAAAAAA")!, displayName: "iPhone",
                     environment: .sandbox),
      for: h.lab)
    await h.store.recordHandshake(
      HandshakeRecord(outcome: .known(.compatible), contract: ContractVersion(major: 1, minor: 2),
                      capabilities: ["push", "writes"], at: Date(),
                      device: DeviceWriteHintRecord(ack: true, silence: true, denial: nil, at: Date())), for: h.lab)
  }

  private static let everything = GlanceActionContributor.Offer(ack: true, silence: true)

  /// A background refresh starts Notifications alone, with no new handshake.
  @Test("Notifications start-up alone settles the offer from the saved hint before it sets the categories")
  func notificationsStartSettlesTheOffer() async throws {
    let h = try GlanceHarness()
    try await pairLab(h)
    let glance = h.install()
    #expect(glance.actionContributor.current == .none)
    var atLoad: GlanceActionContributor.Offer?
    let settle = try #require(h.notifications.identityDidLoad)
    let before = try categoryCalls(h)
    h.notifications.identityDidLoad = {
      settle()
      atLoad = glance.actionContributor.current
      #expect((try? self.categoryCalls(h)) == before)
    }
    await h.notifications.start()
    #expect(atLoad == Self.everything)
    #expect(glance.actionContributor.actions(for: .alertFiring).map(\.identifier)
              == GlanceActionID.allCases.map(\.rawValue))
    #expect(try categoryCalls(h) > before)
    await glance.start()
    #expect(glance.actionContributor.current == Self.everything)
  }

  @Test("The next launch registers the last settled offer until the identity is known")
  func launchStartsFromTheLastOffer() async throws {
    let h = try GlanceHarness()
    let offers = GlanceActionOfferStore(defaults: h.notifications.platform.defaults())
    #expect(offers.load() == .none)
    offers.save(Self.everything)
    let glance = h.install()
    #expect(glance.actionContributor.current == Self.everything)
    // Push is off: start-up takes the actions away and remembers that.
    await h.startStore()
    await h.notifications.start()
    #expect(glance.actionContributor.current == .none)
    #expect(offers.load() == .none)
  }

  @Test("A saved offer survives as each combination", arguments: [(false, false), (true, false), (false, true), (true, true)])
  func offerRoundTrips(_ ack: Bool, _ silence: Bool) throws {
    let h = try GlanceHarness()
    let offers = GlanceActionOfferStore(defaults: h.notifications.platform.defaults())
    offers.save(Self.everything)
    let offer = GlanceActionContributor.Offer(ack: ack, silence: silence)
    offers.save(offer)
    #expect(offers.load() == offer)
  }
}
