import ConnectionStore
import Foundation
import NotificationsCore
import PulseKit
import Testing
@testable import Notifications

/// One case per row of the tap plan table.
@Suite("TapPlanner")
struct TapPlannerTests {
  static let a = ServerID(raw: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!)
  static let b = ServerID(raw: UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!)
  static let c = ServerID(raw: UUID(uuidString: "00000000-0000-0000-0000-00000000000C")!)
  static let fp = "0000000000000001"
  static let delivered = Date(timeIntervalSince1970: 1_000)
  static let now = Date(timeIntervalSince1970: 2_000)
  static let live = ConnectionState.live(lastHeard: Date(timeIntervalSince1970: 1_900))

  static func key(_ id: ServerID) -> PushServerKey { PushServerKey(raw: id.raw) }

  static func note(_ destination: TapDestination, kind: InterpretedKind = .alert,
                   title: String? = "ExampleHostDown") -> InterpretedNotification {
    InterpretedNotification(kind: kind, title: title, body: title == nil ? nil : "body",
                            severity: kind == .alert ? .critical : nil, status: kind == .alert ? .firing : nil,
                            destination: destination, badge: nil, deliveredAt: delivered, collapseId: nil,
                            formatVersion: 1, fallbacks: [])
  }

  static func context(active: ServerID?, state: ConnectionState?, saved: Set<ServerID> = [a, b]) -> TapContext {
    TapContext(active: active, state: state, saved: saved)
  }

  static func plan(_ n: InterpretedNotification, _ attribution: PushAttribution?, _ c: TapContext) -> TapPlan {
    TapPlanner.plan(n, attribution: attribution, context: c, now: now)
  }

  static func spec(_ plan: TapPlan) -> SheetSpec? {
    if case .present(let spec) = plan.sheet { return spec }
    return nil
  }

  static func route(_ path: String, _ server: ServerID?, _ params: [String: String] = [:]) -> TapPlan.RouteCall {
    TapPlan.RouteCall(path: path, server: server, params: params)
  }

  // MARK: Row 1

  @Test func row1LiveAlertOpensDetail() {
    let p = Self.plan(Self.note(.alert(fingerprint: Self.fp)), .pushServer(Self.key(Self.a)),
                      Self.context(active: Self.a, state: Self.live))
    #expect(p == TapPlan(route: Self.route("alert", Self.a, ["fp": Self.fp]), sheet: .dismiss, logAction: "alert"))
  }

  // MARK: Row 2

  @Test func row2InactiveSwitchesThenSheet() throws {
    let n = Self.note(.alert(fingerprint: Self.fp))
    let p = Self.plan(n, .pushServer(Self.key(Self.a)), Self.context(active: Self.b, state: Self.live))
    #expect(p.route == Self.route("home", Self.a))
    #expect(p.logAction == "switchSheet")
    let spec = try #require(Self.spec(p))
    #expect(spec.snapshot == PayloadSnapshot(n))
    #expect(spec.label == .serverUnreachable)
    #expect(spec.nameServer == Self.a)
    #expect(spec.handoff == PayloadHandoff(server: Self.a, fingerprint: Self.fp, tappedAt: Self.now))
    #expect(!spec.awaitingAttribution)
  }

  @Test func row2ActiveNotLiveSheetOnly() throws {
    let p = Self.plan(Self.note(.alert(fingerprint: Self.fp)), .pushServer(Self.key(Self.a)),
                      Self.context(active: Self.a, state: .unreachable))
    #expect(p.route == nil)
    #expect(p.logAction == "sheet")
    let spec = try #require(Self.spec(p))
    #expect(spec.label == .serverUnreachable)
    #expect(spec.nameServer == Self.a)
    #expect(spec.handoff == PayloadHandoff(server: Self.a, fingerprint: Self.fp, tappedAt: Self.now))
    #expect(!spec.awaitingAttribution)
  }

  @Test func row2StaleIsNotLive() throws {
    let p = Self.plan(Self.note(.alert(fingerprint: Self.fp)), .pushServer(Self.key(Self.a)),
                      Self.context(active: Self.a, state: .stale(lastHeard: Self.now)))
    #expect(p.route == nil)
    #expect(p.logAction == "sheet")
    let spec = try #require(Self.spec(p))
    #expect(spec.label == .serverUnreachable)
    #expect(spec.nameServer == Self.a)
    #expect(spec.handoff?.server == Self.a)
    #expect(spec.handoff?.fingerprint == Self.fp)
  }

  // MARK: Row 2a

  @Test func row2aNoSnapshotOpensDetailDirectly() {
    let p = Self.plan(Self.note(.alert(fingerprint: Self.fp), title: nil), .pushServer(Self.key(Self.a)),
                      Self.context(active: Self.b, state: Self.live))
    #expect(p == TapPlan(route: Self.route("alert", Self.a, ["fp": Self.fp]), sheet: .dismiss, logAction: "alert"))
  }

  // MARK: Row 3

  @Test func row3SavedFormerIsNamed() throws {
    let p = Self.plan(Self.note(.alert(fingerprint: Self.fp)), .formerServer(Self.key(Self.b)),
                      Self.context(active: Self.a, state: Self.live))
    #expect(p.route == nil)
    #expect(p.logAction == "sheetNoLongerConnected")
    let spec = try #require(Self.spec(p))
    #expect(spec.label == .serverNoLongerConnected)
    #expect(spec.nameServer == Self.b)
    #expect(spec.handoff == nil)
    #expect(!spec.awaitingAttribution)
  }

  @Test func row3UnsavedFormerIsUnnamed() throws {
    let p = Self.plan(Self.note(.invalidAlert(hasSnapshot: true)), .formerServer(Self.key(Self.c)),
                      Self.context(active: Self.a, state: Self.live))
    #expect(p.route == nil)
    #expect(p.logAction == "sheetNoLongerConnected")
    let spec = try #require(Self.spec(p))
    #expect(spec.label == .serverNoLongerConnected)
    #expect(spec.nameServer == nil)
    #expect(spec.handoff == nil)
  }

  @Test func row3PushOffIsUnnamed() throws {
    let p = Self.plan(Self.note(.alert(fingerprint: Self.fp)), .pushOff,
                      Self.context(active: Self.a, state: Self.live))
    #expect(p.route == nil)
    #expect(p.logAction == "sheetNoLongerConnected")
    let spec = try #require(Self.spec(p))
    #expect(spec.label == .serverNoLongerConnected)
    #expect(spec.nameServer == nil)
    #expect(spec.handoff == nil)
  }

  // MARK: Row 3a

  @Test func row3aNoSnapshotOpensHome() {
    let p = Self.plan(Self.note(.alert(fingerprint: Self.fp), title: nil), .formerServer(Self.key(Self.b)),
                      Self.context(active: Self.a, state: Self.live))
    #expect(p == TapPlan(route: Self.route("home", nil), sheet: .dismiss, logAction: "home"))
  }

  // MARK: Row 4

  @Test func row4InvalidFingerprintNotLiveSheetWithoutHandoff() throws {
    let p = Self.plan(Self.note(.invalidAlert(hasSnapshot: true)), .pushServer(Self.key(Self.a)),
                      Self.context(active: Self.b, state: Self.live))
    #expect(p.route == Self.route("home", Self.a))
    #expect(p.logAction == "switchSheet")
    let spec = try #require(Self.spec(p))
    #expect(spec.label == .serverUnreachable)
    #expect(spec.nameServer == Self.a)
    #expect(spec.handoff == nil)
    #expect(!spec.awaitingAttribution)
  }

  // MARK: Row 4b

  @Test func row4bInvalidFingerprintLiveOpensHome() {
    let p = Self.plan(Self.note(.invalidAlert(hasSnapshot: true)), .pushServer(Self.key(Self.a)),
                      Self.context(active: Self.a, state: Self.live))
    #expect(p == TapPlan(route: Self.route("home", Self.a), sheet: .dismiss, logAction: "home"))
  }

  @Test func row4bInvalidFingerprintNoSnapshotOpensHome() {
    let p = Self.plan(Self.note(.invalidAlert(hasSnapshot: false), title: nil), .pushServer(Self.key(Self.a)),
                      Self.context(active: Self.b, state: .unreachable))
    #expect(p == TapPlan(route: Self.route("home", Self.a), sheet: .dismiss, logAction: "home"))
  }

  // MARK: Row 5

  @Test func row5AlertsOnPushServer() {
    let p = Self.plan(Self.note(.alerts, kind: .summary, title: "12 alerts changed"), .pushServer(Self.key(Self.a)),
                      Self.context(active: Self.b, state: Self.live))
    #expect(p == TapPlan(route: Self.route("alerts", Self.a), sheet: .dismiss, logAction: "alerts"))
  }

  // MARK: Row 6

  static let homeSources: [(String, InterpretedKind, String?)] = [
    ("test", .test, "Test"),
    ("unknown kind", .unknownKind, "Something"),
    ("unknown screen", .alert, "ExampleHostDown"),
    ("undecodable", .undecodable, nil),
  ]

  @Test(arguments: 0..<4)
  func row6HomeOnPushServer(_ index: Int) {
    let (_, kind, title) = Self.homeSources[index]
    let p = Self.plan(Self.note(.home, kind: kind, title: title), .pushServer(Self.key(Self.a)),
                      Self.context(active: Self.b, state: Self.live))
    #expect(p == TapPlan(route: Self.route("home", Self.a), sheet: .dismiss, logAction: "home"))
  }

  @Test func row6CoversEverySource() {
    #expect(Self.homeSources.map(\.0) == ["test", "unknown kind", "unknown screen", "undecodable"])
  }

  // MARK: Row 7

  @Test func row7NotASavedPushServerOpensHome() {
    let home = TapPlan(route: Self.route("home", nil), sheet: .dismiss, logAction: "home")
    let c = Self.context(active: Self.a, state: Self.live)
    #expect(Self.plan(Self.note(.alerts, kind: .summary), .pushOff, c) == home)
    #expect(Self.plan(Self.note(.alerts, kind: .summary), .formerServer(Self.key(Self.b)), c) == home)
    #expect(Self.plan(Self.note(.home, kind: .test), .pushServer(Self.key(Self.c)), c) == home)
  }

  // MARK: Row 8

  @Test func row8HoldExpiredSheetAwaitsAttribution() throws {
    let p = Self.plan(Self.note(.alert(fingerprint: Self.fp)), nil, Self.context(active: Self.a, state: Self.live))
    #expect(p.route == nil)
    #expect(p.logAction == "sheetUnattributed")
    let spec = try #require(Self.spec(p))
    #expect(spec.label == .serverUnreachable)
    #expect(spec.nameServer == nil)
    #expect(spec.handoff == nil)
    #expect(spec.awaitingAttribution)
  }

  // MARK: Row 8a

  @Test func row8aHoldExpiredOtherwiseHome() {
    let home = TapPlan(route: Self.route("home", nil), sheet: .dismiss, logAction: "home")
    let c = Self.context(active: Self.a, state: Self.live)
    #expect(Self.plan(Self.note(.alerts, kind: .summary), nil, c) == home)
    #expect(Self.plan(Self.note(.home, kind: .test), nil, c) == home)
    #expect(Self.plan(Self.note(.alert(fingerprint: Self.fp), title: nil), nil, c) == home)
  }

  // MARK: Guards

  static let attributions: [PushAttribution?] = [
    nil, .pushOff, .pushServer(key(a)), .pushServer(key(c)), .formerServer(key(b)), .formerServer(key(c)),
  ]
  static let contexts: [TapContext] = [
    context(active: a, state: live), context(active: b, state: live), context(active: a, state: .unreachable),
    context(active: a, state: .stale(lastHeard: now)), context(active: nil, state: nil),
  ]

  @Test func invalidFingerprintIsNeverRoutedToAlert() {
    let bad = ["XYZ", "", "000000000000000", "00000000000000001", "000000000000000G", "ABCDEF0123456789"]
    #expect(bad.allSatisfy { !TapPlanner.isFingerprint($0) })
    #expect(TapPlanner.isFingerprint(Self.fp))
    var checked = 0
    for fp in bad {
      for title in ["ExampleHostDown", nil] as [String?] {
        for attribution in Self.attributions {
          for c in Self.contexts {
            let p = Self.plan(Self.note(.alert(fingerprint: fp), title: title), attribution, c)
            #expect(p.route?.path != "alert")
            #expect(p.route?.params["fp"] == nil)
            #expect(Self.spec(p)?.handoff == nil)
            checked += 1
          }
        }
      }
    }
    #expect(checked > 0)
  }

  @Test func holdExpiredSheetIsNeverNoLongerConnected() {
    let destinations: [TapDestination] = [
      .alert(fingerprint: Self.fp), .alert(fingerprint: "XYZ"), .invalidAlert(hasSnapshot: true),
      .invalidAlert(hasSnapshot: false), .alerts, .home,
    ]
    var sheets = 0
    for destination in destinations {
      for title in ["ExampleHostDown", nil] as [String?] {
        for c in Self.contexts {
          let p = Self.plan(Self.note(destination, title: title), nil, c)
          if let spec = Self.spec(p) {
            sheets += 1
            #expect(spec.label == .serverUnreachable)
            #expect(spec.awaitingAttribution)
          }
        }
      }
    }
    #expect(sheets > 0)
  }
}
