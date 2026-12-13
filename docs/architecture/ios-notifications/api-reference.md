# API Reference

Public API of the three iOS Notifications targets: `Notifications` (the app module), `NotificationsCore` (pure logic) and PulseKit's `Push/` folder (wire types and client methods). Signatures are copied from the source. Foundation types (`ConnectionStore`, `ServerID`, `SavedServer`, `Router`, `NoticeCenter`, `SectionIndicator`, `SettingsContribution`, `DiagnosticsContribution`) come from `ConnectionStore` and `AppShell`. `OnboardingCoordinator` comes from `Onboarding`, `MonitoringCoordinator` from `Monitoring`. Shared wire types (`PulseClient`, `PulseError`, `OpenEnum`, `ContractFallback`, `AlertsPayload`, `WireTimestamp`) come from `PulseKit`.

All `NotificationsCore` functions are pure, synchronous and total: no I/O, no clock reads, no logging, and nothing traps on wire input. All stateful `Notifications` types are `@MainActor`. The device credential is never logged, printed or reflected: `DeviceCredential` redacts itself, and every read of the raw value goes through `revealForAuthorization()`.

For how these pieces fit together, see [Architecture](./architecture.md). For a step-by-step wiring walkthrough, see the [Integration Guide](./guides/integration.md). For an overview, see the [README](./README.md).

---

## Notifications: composition and runtime

### `NotificationsModule.install(store:onboarding:router:monitoring:notices:otherModalPresented:platform:) -> NotificationsCoordinator`

Builds the module, registers the push removal participant on the store, attaches the pairing link claim to onboarding's broker, attaches the coordinator as the registrar's APNs sink, and arms capability observation. It performs no network or Keychain I/O and runs no job: it reads the push defaults once and starts the idle push-lane worker. `start()` does the rest. Call it once, after `MonitoringModule.install`.

```swift
@MainActor
public static func install(store: ConnectionStore, onboarding: OnboardingCoordinator, router: Router,
                           monitoring: MonitoringCoordinator, notices: NoticeCenter,
                           otherModalPresented: @escaping @MainActor () -> Bool,
                           platform: NotificationsPlatform = .live) -> NotificationsCoordinator
```

**Parameters:**
- `store` (`ConnectionStore`): the saved servers, the Keychain attachments and the client factory.
- `onboarding` (`OnboardingCoordinator`): its broker receives the `pair` link claim.
- `router` (`Router`): notification taps raise routes through it.
- `monitoring` (`MonitoringCoordinator`): the badge controller reads the alerts view from it.
- `notices` (`NoticeCenter`): receives the removed-by-server and move-warning notices.
- `otherModalPresented` (`@MainActor () -> Bool`): `true` while another app modal is up, so pairing sheets wait.
- `platform` (`NotificationsPlatform`, optional): every system seam. Defaults to `.live`.

**Returns:** `NotificationsCoordinator`: the module's single entry object. Inject it with `.environment` and hand it to `NotificationsEntryPoint.shared.fill(_:)`.

**Example:**
```swift
import AppShell
import ConnectionStore
import Monitoring
import Notifications
import Onboarding

@MainActor
func makeNotifications(store: ConnectionStore, onboarding: OnboardingCoordinator, router: Router,
                       monitoring: MonitoringCoordinator, notices: NoticeCenter) -> NotificationsCoordinator {
  let notifications = NotificationsModule.install(
    store: store, onboarding: onboarding, router: router, monitoring: monitoring, notices: notices,
    otherModalPresented: { onboarding.isPresentingConfirmation })
  // The app delegate may already hold an APNs token, a tap or a background task.
  NotificationsEntryPoint.shared.fill(notifications)
  return notifications
}
```

### `NotificationsCoordinator`

`@MainActor @Observable public final class NotificationsCoordinator: APNsTokenSink`. The module's single entry object: start-up, scene hooks, APNs callbacks, status, identity and the sheets. Push state changes only inside the internal push controller; the coordinator reads it, forwards operator actions to it, and owns the start-up order. Only `NotificationsModule.install` creates one.

| Member | Description |
|---|---|
| `public let identity: DeviceIdentityProvider` | This device's push identity for other features |
| `public var status: NotificationStatus { get }` | The resolved status, from `StatusResolver.resolve(_:)` over the current inputs |
| `public var settingsIndicator: SectionIndicator? { get }` | `.attention(…)` while `status.isProblem`, else `nil`. Feed it to the Settings tab's indicator |
| `public var isPresentingPairingModal: Bool { get }` | A pairing sheet (enable, move, re-pair, permission guidance, result) is up |
| `public var isPresentingModal: Bool { get }` | A pairing sheet or the payload-only sheet is up. The app holds routes while this is `true` |
| `@ObservationIgnored public let platform: NotificationsPlatform` | Read-only, so Debug start-up can pass it to `NotificationsDebugSeed.apply` |
| `public func start() async` | Waits (bounded) for the saved server list, locates the pairing, seeds the epoch log, cleans up leftovers, marks readiness and starts delivery. Idempotent: a second caller awaits the first run. Never throws; Keychain failures surface as unreadable or a storage fault |
| `public func sceneBecameActive()` | Re-reads permission, retries an unreadable locate and undeleted pairings, requests at most one registration refresh, posts a pending removed notice, and corrects the badge. Before `start()` finishes, it is remembered and run at the end of `start()` |
| `public func sceneEnteredBackground()` | Schedules the next background refresh and stops a badge read in flight |
| `public func handleBackgroundRefresh(_ task: any BackgroundRefreshTask) async` | One registration refresh when paired and not suspended. Completes `task` exactly once, on success, skip or expiry. A run's outcome is never a status |
| `public func didReceiveAPNsToken(_ token: Data)` | Keeps the token in memory only. After start-up, a token that differs from the confirmed one requests one refresh. Logs a short suffix only |
| `public func didFailAPNs(_ error: any Error)` | Logs the error domain and code. Records nothing by itself: only a registration that needed the token records `apnsUnavailable` |
| `public func yieldPairing(then deliver: @escaping @MainActor () -> Void)` | Takes an open pairing sheet down, then runs `deliver` (for example a new connect link) |
| `public func register(categoryContributor: any NotificationCategoryContributor)` | Re-sets the four categories with the contributor's actions |
| `public func setPresentationGate(_ gate: @escaping @MainActor () -> Bool)` | Payload-only content is published only while `gate` returns `true`. Installed once by the composition root |
| `public var settingsContribution: SettingsContribution { get }` | The Settings › Notifications section. See [Notifications: views and modifiers](#notifications-views-and-modifiers) |
| `public var diagnosticsContribution: DiagnosticsContribution { get }` | The Diagnostics › Notifications section |
| `public func pushServerMarker(for server: ServerID) -> AnyView?` | The push-server marker for a Settings server row |

**Example**, driving the coordinator from the app:
```swift
import Notifications
import SwiftUI

struct NotificationsLifecycle: ViewModifier {
  let notifications: NotificationsCoordinator
  @Environment(\.scenePhase) private var scenePhase

  func body(content: Content) -> some View {
    content
      .task { await notifications.start() }
      .onChange(of: scenePhase, initial: true) { _, phase in
        switch phase {
        case .active: notifications.sceneBecameActive()
        case .background: notifications.sceneEnteredBackground()
        default: break
        }
      }
  }
}
```

### `NotificationsEntryPoint`

`@MainActor public final class`. The process-wide box the app delegate holds before the object graph exists. It owns the `NotificationDelegate` (the notification center holds its delegate weakly), the `PendingResponseBuffer` that holds a cold-launch tap, and the latest APNs callback and background-task launch that arrive before `fill(_:)`. The order of the delegate's launch callback and `fill(_:)` does not matter.

| Member | Description |
|---|---|
| `public static let shared: NotificationsEntryPoint` | The process-wide box |
| `public let responses: PendingResponseBuffer` | Adopted by the coordinator in `fill`, released into the tap router when `start()` finishes |
| `public private(set) var coordinator: NotificationsCoordinator?` | The coordinator, once filled |
| `public func applicationDidFinishLaunching(registerForRemoteNotifications: () -> Void)` | Call once from `didFinishLaunching`, before it returns. In order: sets the center delegate, registers the background launch handler, sets the four base categories with no actions, and calls `registerForRemoteNotifications` when the persisted epoch log says push was on. No authorisation check and no Keychain read |
| `public func didReceiveAPNsToken(_ token: Data)` | Forwards to the coordinator, or keeps it (latest only) until `fill`. Never logged here |
| `public func didFailAPNs(_ error: any Error)` | Forwards to the coordinator, or keeps it (latest only) until `fill`. A token and a failure replace each other |
| `public func fill(_ coordinator: NotificationsCoordinator)` | Called once by the composition root. Replays a held APNs event and background task. The same coordinator again is ignored; a different one is a programmer error (`.fault` `push.entry.refill`, an `assertionFailure` in Debug) and is ignored |

**Example:**
```swift
import Notifications
import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
  private let entry = NotificationsEntryPoint.shared

  func application(_ application: UIApplication,
                   didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
    entry.applicationDidFinishLaunching(registerForRemoteNotifications: {
      application.registerForRemoteNotifications()
    })
    return true
  }

  func application(_ application: UIApplication,
                   didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    entry.didReceiveAPNsToken(deviceToken)   // forwarded unmodified; never logged
  }

  func application(_ application: UIApplication,
                   didFailToRegisterForRemoteNotificationsWithError error: any Error) {
    entry.didFailAPNs(error)
  }
}
```

### `DeviceIdentityProvider`

`@MainActor @Observable public final class`. Exposes this device's push identity and, for the push server only, its credential. The identity lives in the app's Keychain attachments and in memory only. Get it from `NotificationsCoordinator.identity`; its initialiser is internal.

```swift
public private(set) var identity: DeviceIdentity?   // nil while push is off

/// The credential, only when `server` is the push server and the attachment reads. Read from the Keychain on every
/// call and never cached. A read failure logs a store fault (never the value) and returns nil.
public func credential(for server: ServerID) -> DeviceCredential?

/// A new stream per caller, keeping the newest 8 changes. Finishes when its task is cancelled or the provider is
/// deallocated.
public func changes() -> AsyncStream<DeviceIdentityChange>
```

### `DeviceIdentity`

```swift
public struct DeviceIdentity: Sendable, Equatable {
  public let server: ServerID              // the saved server push is enabled for
  public let deviceID: DeviceID            // non-secret; as shown in the server's device list
  public let displayName: String           // the name sent at redemption
  public let status: NotificationStatus    // the resolved status
  public let environment: PushEnvironment  // the APNs environment last confirmed by the server
  public let lastRefreshAt: Date?          // local time of the last successful registration
}
```

The initialiser is internal: only the module builds identities.

### `DeviceIdentityChange`

A change other features observe so they stop using a credential the moment it is deleted.

```swift
public enum DeviceIdentityChange: Sendable, Equatable {
  case enabled(ServerID)
  case moved(from: ServerID, to: ServerID?)
  case revoked(ServerID)
  case turnedOff(ServerID)
  case serverRemoved(ServerID)
  case statusChanged(NotificationStatus)
}
```

| Case | Published when |
|---|---|
| `enabled(_:)` | A redemption succeeded for the server |
| `moved(from:to:)` | The old pairing is released before a re-pair or move redeems. Always published with `to: nil`; the following `enabled` names the new server |
| `revoked(_:)` | The server refused the credential (`401 UNAUTHORIZED` with a Pulse envelope) |
| `turnedOff(_:)` | The operator turned push off |
| `serverRemoved(_:)` | The push server was removed from the saved list |
| `statusChanged(_:)` | The resolved status changed (not published while push is off with no identity) |

**Example**, a feature that holds the credential only while it is valid:
```swift
import ConnectionStore
import Notifications
import PulseKit

@MainActor
final class PushCredentialUser {
  private let identity: DeviceIdentityProvider
  private(set) var credential: DeviceCredential?

  init(identity: DeviceIdentityProvider) { self.identity = identity }

  func follow(server: ServerID) async {
    credential = identity.credential(for: server)
    for await change in identity.changes() {
      switch change {
      case .revoked(let id), .turnedOff(let id), .serverRemoved(let id), .moved(from: let id, to: _):
        if id == server { credential = nil }
      case .enabled(let id):
        if id == server { credential = identity.credential(for: server) }
      case .statusChanged:
        break
      }
    }
  }
}
```

`DeviceCredential` prints as `<redacted>`, so the stored property above is safe to dump in a debugger. Read the raw value only to build an `Authorization` header.

---

## Notifications: views and modifiers

The Settings section, the Diagnostics section, the pairing sheets, the payload-only sheet, the status label and the server marker are internal views. The app reaches them only through the modifier and the three coordinator members below.

### `NotificationsPresentations`

`public struct NotificationsPresentations: ViewModifier`. Presents the coordinator's current sheet: the pairing steps (enable, move, re-pair, permission guidance, result) and the payload-only view of a notification. A step change updates the open sheet in place. Attach it once, at the root.

```swift
public init(notifications: NotificationsCoordinator)
public func body(content: Content) -> some View
```

**Example:**
```swift
import AppShell
import Notifications
import SwiftUI

struct RootScene: View {
  let notifications: NotificationsCoordinator
  let router: Router

  var body: some View {
    ContentView()
      .modifier(NotificationsPresentations(notifications: notifications))
      .onChange(of: notifications.isPresentingModal, initial: true) { _, modal in
        router.isAppModalPresented = modal
      }
      .environment(notifications)
  }
}

struct ContentView: View { var body: some View { Text("Pulse") } }
```

### `settingsContribution`, `diagnosticsContribution` and `pushServerMarker(for:)`

```swift
extension NotificationsCoordinator {
  /// Settings › Notifications: id "notifications", order 100, between the server list and the Diagnostics group.
  public var settingsContribution: SettingsContribution { get }
  /// Diagnostics › Notifications: id "notifications", order 100, after the built-in sections.
  public var diagnosticsContribution: DiagnosticsContribution { get }
  /// The push-server marker for a Settings server row, or nil for any other server and while push is off.
  public func pushServerMarker(for server: ServerID) -> AnyView?
}
```

The Settings section is visible while a pairing exists, a removed notice or warning is pending, or any saved server's latest handshake lists `push`. It shows the status (with icon and text), the enable and turn-off actions, the per-severity preference rows and pending warnings. The Diagnostics section shows the push server, device id, state, environment, last refresh, last error code and time, pending sync, permission summary and last background run. No section shows the credential or the APNs token.

**Example:**
```swift
import AppShell
import Notifications
import Settings
import SwiftUI

@MainActor
func registerSettings(_ sections: SectionRegistry, notifications: NotificationsCoordinator) {
  sections.register(.settings, indicator: { [notifications] in notifications.settingsIndicator }) {
    SettingsRoot(contributions: [notifications.settingsContribution],
                 diagnostics: [notifications.diagnosticsContribution],
                 rowAccessory: { [notifications] id in notifications.pushServerMarker(for: id) })
  }
}
```

---

## Notifications: platform seams

### `NotificationsPlatform`

`public struct NotificationsPlatform: Sendable`. Every system seam the module touches, gathered so tests and Debug wiring can replace them.

```swift
public var center: any NotificationCenterClient
public var registrar: any RemoteRegistrar
public var scheduler: any BackgroundRefreshScheduler
public var deviceInfo: any DeviceInfo
public var clock: any Clock<Duration>
public var wallClock: @Sendable () -> Date
public var defaults: @Sendable () -> UserDefaults
public var environment: PushEnvironment           // sandbox in Debug builds, production in Release; never operator-chosen
public var backgroundTaskIdentifier: String
#if DEBUG
public var debugStartDelay: Duration? = nil       // start() sleeps for it before marking readiness; nil in .live
#endif

public init(center: any NotificationCenterClient, registrar: any RemoteRegistrar,
            scheduler: any BackgroundRefreshScheduler, deviceInfo: any DeviceInfo, clock: any Clock<Duration>,
            wallClock: @escaping @Sendable () -> Date, defaults: @escaping @Sendable () -> UserDefaults,
            environment: PushEnvironment, backgroundTaskIdentifier: String)

/// The real system seams: UNUserNotificationCenter, UIApplication, BGTaskScheduler, UIDevice, ContinuousClock,
/// UserDefaults.standard, and the PulsePushEnvironment Info.plist key. Unit tests never evaluate it.
@MainActor public static var live: NotificationsPlatform { get }

/// "<bundleID>.push-refresh"; must match BGTaskSchedulerPermittedIdentifiers in Info.plist.
public static func backgroundTaskIdentifier(bundleID: String) -> String
```

A missing or invalid `PulsePushEnvironment` Info.plist value is an `assertionFailure` in Debug (then `.sandbox`) and `.production` in Release.

**Example:**
```swift
import Notifications

@MainActor
func notificationsPlatform() -> NotificationsPlatform {
  #if DEBUG
  return .debugStubbed(apnsToken: StubPlatform.placeholderToken, permission: .grantedForStub,
                       grantsWhenAsked: true, startDelay: nil, live: .live)
  #else
  return .live
  #endif
}
```

### Seam protocols

```swift
/// The notification-center operations the module uses.
public protocol NotificationCenterClient: Sendable {
  func requestAuthorization(_ options: UNAuthorizationOptions) async throws -> Bool
  func notificationSettings() async -> PermissionSnapshot
  func setCategories(_ categories: Set<UNNotificationCategory>)
  func removeAllDelivered()
  func setBadgeCount(_ count: Int) async throws
  #if DEBUG
  func add(_ request: UNNotificationRequest) async throws   // Debug injection only
  #endif
}

/// Receives APNs results. NotificationsCoordinator conforms.
@MainActor public protocol APNsTokenSink: AnyObject {
  func didReceiveAPNsToken(_ token: Data)
  func didFailAPNs(_ error: any Error)
}

/// Registers the app for remote notifications.
public protocol RemoteRegistrar: Sendable {
  @MainActor func register()                          // idempotent
  @MainActor func attach(sink: any APNsTokenSink)     // default: does nothing (live tokens arrive via the app delegate)
}

/// The system registrar: UIApplication.shared.registerForRemoteNotifications().
public struct LiveRemoteRegistrar: RemoteRegistrar {
  public init()
  @MainActor public func register()
}

/// Schedules the background app refresh that keeps the registration fresh.
public protocol BackgroundRefreshScheduler: Sendable {
  func submit(earliest: Date) throws
  func cancel()
}

/// A running background task.
public protocol BackgroundRefreshTask: Sendable {
  func setExpirationHandler(_ handler: @escaping @Sendable () -> Void)
  func setTaskCompleted(success: Bool)
}

/// Device facts the pairing flow and Settings need.
public protocol DeviceInfo: Sendable {
  @MainActor var model: String { get }                  // sanitised into the default display name
  @MainActor var notificationSettingsURL: URL? { get }  // the app's page in iOS Settings
}
```

The live notification center client, background scheduler, background task wrapper and device info are internal; `NotificationsPlatform.live` builds them.

---

## Notifications: delivery

### `NotificationDelegate`

`public final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable`. The notification-center delegate, set at launch by `NotificationsEntryPoint`. Both methods are `nonisolated`. Only the completion-handler variants are implemented: a tap is copied, the completion handler is called at once, the payload is interpreted, and only a `CapturedResponse` leaves.

```swift
public init(sink: @escaping @Sendable (CapturedResponse) -> Void)

/// Foreground presentation, the same for any server or screen. Never interprets the payload.
public nonisolated func userNotificationCenter(
  _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
  withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void)

/// A tap: copy, complete at once, interpret, forward.
public nonisolated func userNotificationCenter(
  _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
  withCompletionHandler completionHandler: @escaping @Sendable () -> Void)
```

### `CapturedResponse` and `ResponseAction`

```swift
public struct CapturedResponse: Sendable, Equatable {
  public let sequence: UInt64                       // monotonic per process, in arrival order
  public let notification: InterpretedNotification  // after fallbacks and validation
  public let action: ResponseAction
  public init(sequence: UInt64, notification: InterpretedNotification, action: ResponseAction)
}

public enum ResponseAction: Sendable, Equatable {
  case open             // UNNotificationDefaultActionIdentifier
  case dismiss          // UNNotificationDismissActionIdentifier (no registered category asks for it)
  case custom(String)   // a contributor's action; routed like .open
}
```

### `PendingResponseBuffer`

`@MainActor public final class`. Holds the latest tap until start-up finishes, for at most `Timing.tapReadinessHold`. A newer response replaces a held one and restarts the hold; a response with an older `sequence` than one already seen is dropped. The buffer drains exactly once. Its initialiser and methods are internal; it is public so `NotificationsEntryPoint.responses` can expose it.

```swift
public enum Release: Sendable, Equatable {
  case ready         // start-up had finished: attribution is possible
  case holdExpired   // the hold expired first: no attribution
}
public typealias Sink = @MainActor (CapturedResponse, Release) -> Void
```

### `NotificationCategoryContributor`

Supplies actions for the Pulse notification categories. Contributors never rename or add categories. Every registration re-sets all four categories with the `NotificationCategoryID` identifiers; actions are concatenated in registration order and de-duplicated by `identifier` (first wins, a duplicate logs a fault).

```swift
public protocol NotificationCategoryContributor: Sendable {
  func actions(for category: NotificationCategoryID) -> [UNNotificationAction]
}
```

**Example:**
```swift
import Notifications
import NotificationsCore
import UserNotifications

struct AcknowledgeActions: NotificationCategoryContributor {
  func actions(for category: NotificationCategoryID) -> [UNNotificationAction] {
    guard category == .alertFiring else { return [] }
    return [UNNotificationAction(identifier: "example.acknowledge", title: "Acknowledge", options: [])]
  }
}

@MainActor
func installActions(_ notifications: NotificationsCoordinator) {
  notifications.register(categoryContributor: AcknowledgeActions())
}
```

A tap on `example.acknowledge` arrives as `ResponseAction.custom("example.acknowledge")` and routes like `.open`.

---

## Notifications: Debug-only API

Everything in this section is compiled only under `#if DEBUG` and is absent from Release builds. Unit tests and the Debug launch-argument wiring use it.

### Stubs

| Type | Signature | Behaviour |
|---|---|---|
| `StubNotificationCenterClient` | `public init(permission: PermissionSnapshot, grantsWhenAsked: Bool = true, forwarding: (any NotificationCenterClient)? = nil)` | Stubs permission. `requestAuthorization` from `.notDetermined` becomes `.authorized` (all enabled) when `grantsWhenAsked`, else `.denied`. With `forwarding`, passes categories, removals, badge and `add` through; without it, records them in `calls`. Also `public func setPermission(_:)` and `public var calls: Calls` |
| `StubNotificationCenterClient.Calls` | `public struct Calls: Sendable, Equatable` | `authorizationRequests`, `categoryIDs: [Set<String>]`, `removeAllDelivered`, `badgeValues: [Int]`, `addedIdentifiers: [String]`; `public init()` |
| `StubRemoteRegistrar` | `public init(token: Data?, delay: Duration = .zero)` | On `register()`, after `delay`, delivers `token` to the attached sink, or calls `didFailAPNs(StubAPNsUnavailable())` when `token == nil`. `public var deliveredToken: Data?`, `public var registerCount: Int` |
| `StubAPNsUnavailable` | `public struct StubAPNsUnavailable: Error, Sendable {}` | The error a token-less `StubRemoteRegistrar` reports |
| `StubBackgroundScheduler` | `public init(failSubmit: Bool = false)` | Records `submits: [Date]` and `cancels: Int`. `failSubmit` makes `submit` throw `StubBackgroundScheduler.SubmitFailed` |
| `StubBackgroundTask` | `public init()` | Records `completions: [Bool]`. `public func expire()` fires the stored expiration handler |
| `StubDeviceInfo` | `public init()` | `public var model = "iPhone"`, `public var notificationSettingsURL: URL? = URL(string: "app-settings:")` |

### `StubPlatform.make(...)`, `PermissionSnapshot.grantedForStub` and `NotificationsPlatform.debugStubbed(...)`

```swift
public enum StubPlatform {
  public static let placeholderToken: Data   // 32 zero bytes
  /// A full stub platform for unit tests. suiteName isolates UserDefaults; remove the suite in teardown.
  public static func make(
    center: StubNotificationCenterClient = .init(permission: .grantedForStub),
    registrar: StubRemoteRegistrar = .init(token: placeholderToken),
    scheduler: StubBackgroundScheduler = .init(), deviceInfo: StubDeviceInfo = .init(),
    clock: any Clock<Duration> = ContinuousClock(), wallClock: @escaping @Sendable () -> Date = { Date() },
    suiteName: String = "pulse.notifications.stub", environment: PushEnvironment = .sandbox
  ) -> NotificationsPlatform
}

extension PermissionSnapshot {
  public static let grantedForStub: PermissionSnapshot   // authorized, every setting enabled
}

extension NotificationsPlatform {
  /// live with the APNs registrar and/or the permission replaced. A replaced center forwards delivery, the badge
  /// and removals to live.center. startDelay sets debugStartDelay.
  public static func debugStubbed(apnsToken: Data?, permission: PermissionSnapshot?, grantsWhenAsked: Bool,
                                  startDelay: Duration?, live: NotificationsPlatform) -> NotificationsPlatform
}
```

**Example**, a unit test platform:
```swift
import Foundation
import Notifications
import NotificationsCore

let center = StubNotificationCenterClient(permission: .grantedForStub)
let scheduler = StubBackgroundScheduler()
let platform = StubPlatform.make(center: center, scheduler: scheduler, suiteName: "pulse.notifications.test")
// ... install the module with `platform`, exercise it, then:
UserDefaults().removePersistentDomain(forName: "pulse.notifications.test")
```

### `NotificationsDebugSeed`

```swift
public enum NotificationsDebugSeed {
  /// removedByServer, needsPermission, unavailableOnServer, registrationFailed, refreshOverdue,
  /// preferencesPendingSync, settingUp, on, off
  public static let knownKeys: Set<String>

  /// Writes the records for one status key for the first saved server, before start() runs. Returns false for an
  /// unknown key and writes nothing; returns true and writes nothing when no server is saved.
  @MainActor
  public static func apply(key: String, store: ConnectionStore, platform: NotificationsPlatform,
                           now: Date) async -> Bool
}
```

The seeded pairing uses an obviously fake placeholder credential and device id, never a real one.

### `DebugTapTiming`

App-side timing of a notification tap, from the delegate's `didReceive` to the first destination shown. It holds no payload data and logs nothing.

```swift
public enum DebugTapTiming {
  public static let alertDetailShown: Notification.Name   // "pulse.debug.alertDetailShown"
  public static let alertDetailKind: String                // "alertDetail"
  public static func recordDidReceive()
  public static var fileURL: URL? { get }                  // simulator shared tmp file; nil elsewhere
  public static func recordDestination(_ kind: String)
  public static func mark(_ name: String)
  public static var summary: String { get }                // "<kind> <ms>" plus " name=<ms>" marks, or ""
}
```

---

## NotificationsCore: registration

### `RegistrationMachine`

The pure reducer the internal push controller drives. No I/O, no clock. It never drops events by generation: an event for a stale generation is the caller's to drop. Effects are returned in execution order: release before acquire, `appendEpoch(nil)` before `cleanUp`, `recordWarning` after the local release, `publish` after the state settles, and network acquisition (`redeem`, `register`) last.

```swift
public enum RegistrationMachine {
  public static func pairingMode(for target: PushServerKey, current: PushServerKey?) -> PairingMode
  public static func reduce(_ state: PushState, _ event: PushEvent) -> (PushState, [PushEffect])
}
```

**Example:**
```swift
import Foundation
import NotificationsCore

let server = PushServerKey(raw: UUID())
let mode = RegistrationMachine.pairingMode(for: server, current: nil)   // .fresh

var (state, effects) = RegistrationMachine.reduce(.initial, .redeemRequested(server: server, mode: mode))
// state.phase == .redeeming(.fresh), effects == [.redeem(server: server)]

(state, effects) = RegistrationMachine.reduce(state, .redeemFinished(.redeemed))
// state.phase == .registering,
// effects == [.appendEpoch(server), .publish(.enabled(server)), .register(.redeemed)]

(state, effects) = RegistrationMachine.reduce(state, .registrationFinished(.ok))
// state.phase == .registered, effects == []
```

### `PushState`

```swift
public struct PushState: Sendable, Equatable {
  public var server: PushServerKey?   // the push server, or the redemption target during .redeeming
  public var generation: UInt64       // increments (wrapping) whenever the push server or its pairing changes
  public var phase: Phase

  public enum Phase: Sendable, Equatable {
    case off                          // push off; a turn-off is in progress when server is non-nil
    case redeeming(PairingMode)       // a redemption, or the release of the old pairing before it
    case registering                  // a PUT is in flight
    case registered                   // paired and idle
    case suspended                    // paired, but the server no longer advertises push
  }

  public init(server: PushServerKey?, generation: UInt64, phase: Phase)
  public static let initial: PushState   // server nil, generation 0, phase .off
}
```

### `PairingMode` and `RefreshReason`

```swift
public enum PairingMode: Sendable, Equatable {
  case fresh                       // no push server yet: nothing to release
  case repair                      // the token is for the current push server: its old pairing is released first
  case move(from: PushServerKey)   // the token is for another server: the current push server is released first
}

/// Why a refresh was triggered. Logged as the `reason` field.
public enum RefreshReason: String, Sendable, Equatable {
  case redeemed, tokenChanged, preferencesChanged, capabilityReturned, activation, background, retry, environmentUnknown
}
```

### `PushEvent`

| Case | Meaning |
|---|---|
| `located(PushServerKey?, suspended: Bool)` | The stored pairing was located (`nil` when none), with its suspended flag |
| `redeemRequested(server: PushServerKey, mode: PairingMode)` | The operator asked to pair. Ignored when `mode` no longer matches the state |
| `oldReleased(unregisterSucceeded: Bool)` | The old pairing's `DELETE` ended, before a re-pair or move redeems |
| `redeemFinished(RedeemOutcome)` | A redemption attempt ended |
| `refreshRequested(RefreshReason)` | A registration refresh was triggered. Acted on only from `.registered` |
| `registrationFinished(RegistrationOutcome)` | A registration `PUT` ended |
| `turnOffRequested` | The operator turned push off |
| `unregisterFinished(succeeded: Bool)` | The turn-off `DELETE` ended |
| `removalPrepared(PushServerKey, unregisterSucceeded: Bool)` | The server is being removed and its `DELETE` has ended |
| `capabilityChanged(PushServerKey, hasPush: Bool)` | The server started or stopped advertising `push` |

### `PushEffect`

| Case | Work the controller performs |
|---|---|
| `unregister(PushServerKey)` | `deleteDevice` with the current credential (best effort) |
| `deleteAttachments(PushServerKey)` | Delete both Keychain attachments for the server |
| `appendEpoch(PushServerKey?)` | Append an epoch; `nil` means push off |
| `cleanUp` | Remove delivered notifications and reset the badge |
| `redeem(server: PushServerKey)` | Redeem the pending token against the server |
| `register(RefreshReason)` | `putDevice` for the current server |
| `recordWarning(oldServer: PushServerKey)` | Add an "old server may still send" warning for a server whose unregister failed |
| `postRemovedNotice(PushServerKey)` | Store the one-time removed notice for a revoked server |
| `publish(IdentityChangeKind)` | Publish a device identity change |
| `setSuspended(Bool)` | Set the pairing record's capability-suspended flag |

### `IdentityChangeKind`

The core form of `DeviceIdentityChange`, keyed by `PushServerKey`. The `Notifications` module maps it to `DeviceIdentityChange` with the same UUIDs. `moved` is never published with a non-nil `to`.

```swift
public enum IdentityChangeKind: Sendable, Equatable {
  case enabled(PushServerKey)
  case moved(from: PushServerKey, to: PushServerKey?)
  case revoked(PushServerKey)
  case turnedOff(PushServerKey)
  case serverRemoved(PushServerKey)
}
```

---

## NotificationsCore: refusal mapping

### `RefusalMapping`

Maps push-route errors to outcomes. Server errors are matched by **code**, never by HTTP status, so a proxy that rewrites a status cannot cause a credential deletion.

```swift
public enum RefusalMapping {
  /// Never returns .redeemed or .storageFailed (the controller produces those). A cancellation maps to .timedOut.
  public static func redeemOutcome(_ error: PulseError) -> RedeemOutcome
  /// For putDevice and deleteDevice. Only a Pulse envelope with UNAUTHORIZED means revoked: a bare 401 from a proxy
  /// (.nonPulse(.unauthorized)) is transient. Never returns .apnsUnavailable or .storage.
  public static func registrationOutcome(_ error: PulseError) -> RegistrationOutcome
  /// true for .ok and .revoked (the server no longer has this device); false otherwise.
  public static func unregisterSucceeded(_ outcome: RegistrationOutcome) -> Bool
}
```

**Example:**
```swift
import NotificationsCore
import PulseKit

func describe(_ error: PulseError) -> String {
  switch RefusalMapping.registrationOutcome(error) {
  case .ok: "registered"
  case .revoked: "removed by the server"
  case .capabilityLost: "push unavailable on this server"
  case .transient(let code): "will retry (\(code.rawValue))"
  }
}
```

### `RedeemOutcome`

| Case | Source |
|---|---|
| `redeemed` | 201 |
| `tokenRefused` | 403 `PAIRING_REFUSED`: invalid, expired or used, one uniform message |
| `capReached` | 409 `DEVICE_CAP_REACHED` |
| `rateLimited` | 429 `RATE_LIMITED`; all outstanding links were invalidated |
| `pushUnavailable` | 503 `PUSH_UNAVAILABLE` |
| `notSetUp` | 405 `METHOD_NOT_ALLOWED`, or the handshake lacks the `push` capability |
| `unreachable` | No route |
| `timedOut` | Timed out or cancelled: the server may have recorded the phone anyway |
| `serverError` | Any other error, including 400, 413, 500 and decoding |
| `storageFailed` | The credential could not be saved (Keychain) |

The pairing token is discarded in every case.

### `RegistrationOutcome` and `RegistrationErrorCode`

```swift
public enum RegistrationOutcome: Sendable, Equatable {
  case ok                                  // 200 for PUT, 204 for DELETE
  case revoked                             // 401 UNAUTHORIZED with an envelope
  case capabilityLost                      // 405 METHOD_NOT_ALLOWED
  case transient(RegistrationErrorCode)    // keep the credential, retry at the next trigger
}
```

`public enum RegistrationErrorCode: String, Codable, Sendable, Equatable` is a secret-free summary of a failed registration, stored with the pairing and shown in Diagnostics. Server `message` text is never kept.

| Case | Meaning | `forcesRegistrationFailed` |
|---|---|---|
| `unreachable` | No route | `false` |
| `timeout` | The request bound elapsed or was cancelled | `false` |
| `pushUnavailable` | 503 `PUSH_UNAVAILABLE` | `false` |
| `serverError` | Another server error | `false` |
| `decoding` | A 2xx body that failed to decode | `false` |
| `certificateUntrusted` | TLS trust failed | `false` |
| `nonPulse` | A non-Pulse response | `false` |
| `apnsUnavailable` | No APNs token in time, or APNs registration failed (recorded by the controller) | `true` |
| `storage` | A Keychain write failed (recorded by the controller) | `true` |

```swift
extension RegistrationErrorCode {
  public var forcesRegistrationFailed: Bool { get }
}
```

---

## NotificationsCore: status

### `NotificationStatus`

The single status the Notifications section shows. Cases are declared in precedence order. `on` carries no server: the app names it from the device identity's server.

| Case | Meaning | `isProblem` |
|---|---|---|
| `removedByServer` | The server refused the credential (401). Shown until re-pairing or the notice is dismissed | `true` |
| `needsPermission` | iOS permission is off: denied, never determined, or every alert presentation disabled | `true` |
| `unavailableOnServer` | The push server stopped advertising `push`, or a push route answered 405 | `true` |
| `registrationFailed` | Never registered, APNs token unavailable, a storage write failed, or the last PUT carrying an unconfirmed APNs token failed | `true` |
| `refreshOverdue(lastSuccess: Date?)` | No successful refresh for more than 14 days | `true` |
| `preferencesPendingSync` | Desired preferences differ from the last confirmed ones | `false` |
| `settingUp` | Redeemed; first registration in flight | `false` |
| `on` | Registered and healthy | `false` |
| `off` | No pairing and no pending removed notice | `false` |

```swift
public enum NotificationStatus: Sendable, Equatable, Hashable {
  public var isProblem: Bool { get }   // exhaustive switch: a new case must be classified to compile
}
```

### `PermissionSnapshot`

iOS notification permission, reduced to what the status needs. The live notification center client builds it from `UNNotificationSettings` (alert style `.none` counts as `.disabled`; an unknown authorisation counts as `.denied`).

```swift
public struct PermissionSnapshot: Sendable, Equatable {
  public enum Authorization: Sendable, Equatable, CaseIterable { case notDetermined, denied, authorized, provisional, ephemeral }
  public enum Setting: Sendable, Equatable, CaseIterable { case enabled, disabled, notSupported }

  public var authorization: Authorization
  public var lockScreen: Setting
  public var notificationCenter: Setting
  public var alertStyle: Setting            // .disabled stands for UNAlertStyle.none
  public var timeSensitive: Setting

  public init(authorization: Authorization, lockScreen: Setting, notificationCenter: Setting, alertStyle: Setting,
              timeSensitive: Setting)

  /// Denied or not determined, or lock screen, notification center and banners all disabled. .notSupported never
  /// counts as disabled; provisional and ephemeral present notifications.
  public var isOff: Bool { get }
  /// Only Time Sensitive is disabled. Never a problem state, and false whenever isOff.
  public var timeSensitiveOff: Bool { get }
}
```

### `StatusInputs` and `StatusResolver`

```swift
public struct StatusInputs: Sendable, Equatable {
  public var hasPairing: Bool               // a pairing record exists for the located push server
  public var permission: PermissionSnapshot?   // nil before the first read (treated as not off)
  public var capabilitySuspended: Bool
  public var neverRegistered: Bool          // confirmedPreferences == nil
  public var registrationInFlight: Bool
  public var hardFailure: Bool              // last error forcesRegistrationFailed
  public var tokenUnconfirmed: Bool         // current APNs token differs from the confirmed one and the last PUT failed
  public var lastRefreshAt: Date?
  public var registeredAt: Date?
  public var preferencesPending: Bool
  public var removedNoticePending: Bool
  public var now: Date                      // injected so the resolver is deterministic

  public init(hasPairing: Bool, permission: PermissionSnapshot?, capabilitySuspended: Bool, neverRegistered: Bool,
              registrationInFlight: Bool, hardFailure: Bool, tokenUnconfirmed: Bool, lastRefreshAt: Date?,
              registeredAt: Date?, preferencesPending: Bool, removedNoticePending: Bool, now: Date)
}

public enum StatusResolver {
  public static let overdueAfter: TimeInterval   // 14 days; exactly 14 days is not overdue
  public static func resolve(_ inputs: StatusInputs) -> NotificationStatus
}
```

First match wins: `removedByServer`, `needsPermission`, `unavailableOnServer`, `registrationFailed`, `refreshOverdue`, `preferencesPendingSync`, `settingUp`, `on`. With no pairing, the result is `removedByServer` when a notice is pending, else `off`. A registered pairing with no date at all is `.refreshOverdue(lastSuccess: nil)`; a last success in the future is not overdue.

**Example:**
```swift
import Foundation
import NotificationsCore

let now = Date()
let inputs = StatusInputs(
  hasPairing: true, permission: PermissionSnapshot(authorization: .authorized, lockScreen: .enabled,
                                                   notificationCenter: .enabled, alertStyle: .enabled,
                                                   timeSensitive: .disabled),
  capabilitySuspended: false, neverRegistered: false, registrationInFlight: false, hardFailure: false,
  tokenUnconfirmed: false, lastRefreshAt: now.addingTimeInterval(-3600), registeredAt: nil,
  preferencesPending: false, removedNoticePending: false, now: now)

let status = StatusResolver.resolve(inputs)          // .on
let note = inputs.permission?.timeSensitiveOff       // true: an informational note, not a problem
```

---

## NotificationsCore: payloads

### `PayloadInterpreter.interpret(userInfo:deliveredAt:) -> InterpretedNotification`

Turns a delivered notification's `userInfo` into an `InterpretedNotification`. Pure, total, and never traps: an object that is not valid JSON is rejected before serialisation. An unusable payload yields `kind == .undecodable` with destination `.home`. Text is re-truncated on Unicode scalar boundaries to `PushLimits.titleBytes` and `PushLimits.bodyBytes` and never interpreted as markup. A fingerprint is validated against `PushLimits.fingerprintPattern` before it becomes a destination.

```swift
public enum PayloadInterpreter {
  public static func interpret(userInfo: [AnyHashable: Any], deliveredAt: Date) -> InterpretedNotification
}
```

**Example:**
```swift
import Foundation
import NotificationsCore

let userInfo: [AnyHashable: Any] = [
  "aps": ["alert": ["title": "HighLatency", "body": "api.example.com p99 above 2 s"],
          "category": "PULSE_ALERT_FIRING", "interruption-level": "active", "badge": 1],
  "pulse": ["v": 1, "kind": "alert", "collapseId": "a-0123456789abcdef",
            "target": ["screen": "alert", "fingerprint": "0123456789abcdef"],
            "alert": ["fingerprint": "0123456789abcdef", "status": "firing", "severity": "warning"]],
]

let notification = PayloadInterpreter.interpret(userInfo: userInfo, deliveredAt: Date())
// notification.kind == .alert
// notification.destination == .alert(fingerprint: "0123456789abcdef")
// notification.decodeOutcome == .ok
let snapshot = PayloadSnapshot(notification)   // non-nil: the title is present
```

### `InterpretedNotification`

What a delivered notification means to the app, after fallbacks and validation. Never persisted.

```swift
public struct InterpretedNotification: Sendable, Equatable {
  public let kind: InterpretedKind
  public let title: String?              // ≤ titleBytes; nil when absent, empty, or undecodable
  public let body: String?               // ≤ bodyBytes; nil only when undecodable
  public let severity: PushSeverity?     // nil for non-alert kinds
  public let status: PushAlertStatus?    // nil for non-alert kinds
  public let destination: TapDestination
  public let badge: Int?                 // aps.badge; diagnostics only
  public let deliveredAt: Date           // UNNotification.date
  public let collapseId: String?         // cut to 64 bytes; nil for test or undecodable
  public let formatVersion: Int?         // pulse.v
  public let fallbacks: Set<PayloadFallback>

  public init(kind: InterpretedKind, title: String?, body: String?, severity: PushSeverity?, status: PushAlertStatus?,
              destination: TapDestination, badge: Int?, deliveredAt: Date, collapseId: String?,
              formatVersion: Int?, fallbacks: Set<PayloadFallback>)

  public var decodeOutcome: PayloadDecodeOutcome { get }   // undecodable, fallback when any applied, else ok
}

public enum InterpretedKind: Sendable, Equatable {
  case alert, summary, test
  case unknownKind    // pulse.kind unknown to this build: show the text, open home
  case undecodable    // shown as the system delivered it; tap opens the Overview root
}

public enum TapDestination: Sendable, Equatable {
  case alert(fingerprint: String)      // fingerprint matched PushLimits.fingerprintPattern
  case invalidAlert(hasSnapshot: Bool) // missing or invalid fingerprint; hasSnapshot when a title is available
  case alerts                          // Firing tab, no filters
  case home                            // home, unknown screen, test, unknown kind, undecodable
}

public enum PayloadDecodeOutcome: String, Sendable, Equatable { case ok, fallback, undecodable }
```

A summary whose target screen is `alert` goes `.home`, because a summary has no single alert to show. The tap router turns a destination into a monitoring route; see `MonitoringRouteGrammar.pushRoute` in the [Monitoring API reference](../ios-monitoring/api-reference.md).

### `PayloadSnapshot`

The content the payload-only view shows. Lives only in the sheet's state.

```swift
public struct PayloadSnapshot: Sendable, Equatable {
  public let title: String
  public let body: String            // "" when absent
  public let severity: PushSeverity  // .unknown when none
  public let status: PushAlertStatus // .firing when none
  public let receivedAt: Date
  public let fingerprint: String?    // nil unless the destination was .alert
  /// nil iff notification.title == nil.
  public init?(_ notification: InterpretedNotification)
}
```

### `PayloadFallback`

`public enum PayloadFallback: String, Sendable, Hashable, CaseIterable`. Which contract fallback or defensive rule changed a value. Diagnostics only.

| Case | Trigger and effect |
|---|---|
| `kind` | `pulse.kind` unknown → `InterpretedKind.unknownKind` |
| `status` | `pulse.alert.status` unknown → `.firing` |
| `severity` | `pulse.alert.severity` unknown → `.unknown` |
| `targetScreen` | `pulse.target.screen` unknown → home |
| `category` | `aps.category` unknown → no category |
| `interruptionLevel` | `aps.interruption-level` unknown (recorded only; the system applied its own) |
| `fingerprint` | An `alert` target whose fingerprint was missing or failed the pattern |
| `missingAlertInfo` | `kind == alert` with no `pulse.alert`: severity `.unknown`, status `.firing` |
| `titleTruncated` | Title re-truncated to `PushLimits.titleBytes` |
| `bodyTruncated` | Body re-truncated to `PushLimits.bodyBytes` |
| `formatVersion` | `pulse.v != 1`; decoded anyway |

### `NotificationCategoryID`

The registered category identifiers. They are an exposed contract: other features attach actions to these exact identifiers through `NotificationCategoryContributor`. No category carries an action by default.

```swift
public enum NotificationCategoryID: String, CaseIterable, Sendable, Hashable {
  case alertFiring = "PULSE_ALERT_FIRING"
  case alertResolved = "PULSE_ALERT_RESOLVED"   // shares the collapse identity of its firing notification
  case alertSummary = "PULSE_ALERT_SUMMARY"
  case test = "PULSE_TEST"                      // `pulse push test`

  /// nil when the payload has no category or an unknown one. A hand-written switch, so a rename on either side
  /// breaks compilation.
  public init?(_ category: OpenEnum<PushCategory>?)
}
```

---

## NotificationsCore: epochs and attribution

### `PushServerKey`

A server identity `NotificationsCore` can name. It carries the same UUID as the app's `ServerID`, which lives in a module `NotificationsCore` cannot import; the `Notifications` module converts between the two.

```swift
public struct PushServerKey: Hashable, Codable, Sendable {
  public let raw: UUID
  public init(raw: UUID)
}
```

### `PushEpoch` and `PushAttribution`

```swift
/// One entry of the append-only push-server log. server == nil means push was off from `since`.
public struct PushEpoch: Codable, Sendable, Equatable {
  public let server: PushServerKey?
  public let since: Date
  public init(server: PushServerKey?, since: Date)
}

/// Who a delivered notification belongs to.
public enum PushAttribution: Sendable, Equatable {
  case pushServer(PushServerKey)     // the current push server, which is saved
  case formerServer(PushServerKey)   // the push server at delivery, but no longer (or no longer saved)
  case pushOff                       // push was off at delivery, or is off now with no matching epoch
}
```

### `PushEpochLog`

Pure operations over the epoch log. Every date comes from the caller.

```swift
public enum PushEpochLog {
  public static let capacity: Int   // 16; older entries are dropped on append

  /// Appends and keeps the newest `capacity`. An epoch older than the last entry is clamped to its `since`.
  /// No de-duplication.
  public static func appending(_ epoch: PushEpoch, to log: [PushEpoch]) -> [PushEpoch]
  /// After a reinstall: an empty log with a located server becomes [{current, .distantPast}]; otherwise unchanged.
  public static func seeded(_ log: [PushEpoch], current: PushServerKey?) -> [PushEpoch]
  /// The entry with the greatest since <= at; among equal `since`, the latest in the array. nil when none.
  public static func epochInForce(at: Date, in epochs: [PushEpoch]) -> PushEpoch?
  public static func attribute(deliveredAt: Date, epochs: [PushEpoch], current: PushServerKey?,
                               saved: Set<PushServerKey>) -> PushAttribution
}
```

**Example:**
```swift
import Foundation
import NotificationsCore

let a = PushServerKey(raw: UUID())
let b = PushServerKey(raw: UUID())
let t0 = Date(timeIntervalSince1970: 1_700_000_000)

var log: [PushEpoch] = []
log = PushEpochLog.appending(PushEpoch(server: a, since: t0), to: log)
log = PushEpochLog.appending(PushEpoch(server: nil, since: t0.addingTimeInterval(600)), to: log)
log = PushEpochLog.appending(PushEpoch(server: b, since: t0.addingTimeInterval(600)), to: log)

PushEpochLog.attribute(deliveredAt: t0.addingTimeInterval(60), epochs: log, current: b, saved: [a, b])
// .formerServer(a)
PushEpochLog.attribute(deliveredAt: t0.addingTimeInterval(900), epochs: log, current: b, saved: [a, b])
// .pushServer(b)
```

---

## NotificationsCore: display name and badge

### `DisplayName`

The phone's display name sent at pairing: a default derived from the device model, and the same validation the redemption request applies.

```swift
public enum DisplayNameProblem: Sendable, Equatable { case empty, tooLong, invalidCharacters }

public enum DisplayName {
  public static let fallback: String   // "iPhone"
  /// NFC-compose, drop scalars the display-name predicate rejects, trim, truncate to PushLimits.displayNameBytes on
  /// a scalar boundary, trim again, fall back when empty. The result always validates.
  public static func sanitise(deviceModel: String) -> String
  /// Exactly as PairingRedeemRequest(validatingToken:displayName:) checks (trim, then charset, then bytes).
  /// Does not normalise. First problem wins: empty, then invalidCharacters, then tooLong.
  public static func validate(_ name: String) -> DisplayNameProblem?
}
```

**Example:**
```swift
import NotificationsCore

let name = DisplayName.sanitise(deviceModel: "iPhone 📱")   // "iPhone"
let problem = DisplayName.validate("Ops phone #2")          // nil
```

### `BadgeCount`

The app badge recomputed from an alerts read, reproducing the server's badge rule.

```swift
public enum BadgeCount {
  public static let heartbeatAlertName: String   // "DeadMansSwitch", matched literally and case-sensitively
  /// nil (leave the badge unchanged) unless payload.alertmanager.state is .known(.current). Otherwise the number of
  /// alerts whose state is .known(.firing) and whose name is not heartbeatAlertName, capped at PushLimits.badgeAlertCap.
  public static func corrected(from payload: AlertsPayload) -> Int?
}
```

---

## PulseKit Push: client methods

Three `PulseClient` methods in an extension. Each makes one attempt with no retry and no cache, bounded by `Timing.pushWriteTimeout` (10 s); a timeout stays distinct from `.unreachable`. Call them on a client made for the push server (`ConnectionStore.makeClient(for:)`), never on the active client.

```swift
extension PulseClient {
  /// POST /api/push/pairings/redeem. Returns the validated credential and device id.
  public func redeemPairing(_ request: PairingRedeemRequest) async throws(PulseError) -> PairingRedemption
  /// PUT /api/push/device with `Authorization: Bearer <credential>`. An unknown environment decodes as .unknown.
  public func putDevice(_ request: DeviceRegistrationRequest, credential: DeviceCredential)
    async throws(PulseError) -> DeviceRegistrationResponse
  /// DELETE /api/push/device. Succeeds only on 204; any other 2xx is .nonPulse(.notJSON).
  public func deleteDevice(credential: DeviceCredential) async throws(PulseError)
}
```

**Throws:** `PulseError`:
- `redeemPairing`: `.server(…)` with `PAIRING_REFUSED` (403), `DEVICE_CAP_REACHED` (409), `RATE_LIMITED` (429), `PUSH_UNAVAILABLE` (503), `METHOD_NOT_ALLOWED` (405), or 400/413/500; `.timeout`, `.unreachable`, `.certificateUntrusted`, `.nonPulse` (redirect, HTML, envelope-less 401/403); `.decoding` when the 201 body does not decode or a field fails its pattern (the diagnostics name no field); `.cancelled`.
- `putDevice`: `.server(401, UNAUTHORIZED)` (revoked, with an envelope), `.server(…)` for 405/400/413/500/503, `.nonPulse(.unauthorized)` (401 without an envelope), `.timeout`, `.unreachable`, `.certificateUntrusted`, `.decoding`, `.cancelled`.
- `deleteDevice`: as `putDevice`, without `.decoding`.

Map any of these with `RefusalMapping`.

**Example:**
```swift
import Foundation
import NotificationsCore
import PulseKit

func pairAndRegister(apnsToken: Data) async throws {
  let client = PulseClient(baseURL: URL(string: "https://pulse.example.com")!)
  // Placeholder only: a real token comes from the `pair` link parameter and is never logged.
  let token = String(repeating: "A", count: 22)
  let request = try PairingRedeemRequest(validatingToken: token,
                                         displayName: DisplayName.sanitise(deviceModel: "iPhone"))
  let redemption = try await client.redeemPairing(request)
  print(redemption.deviceID)      // dev_… (non-secret)
  print(redemption.credential)    // <redacted>

  let body = try DeviceRegistrationRequest(apnsToken: apnsToken, environment: .sandbox,
                                           preferences: .defaults)
  let response = try await client.putDevice(body, credential: redemption.credential)
  print(response.environment.known == nil ? "needs refresh" : "registered")
}
```

---

## PulseKit Push: credentials and identifiers

### `DeviceCredential`

The per-device secret returned by redemption (43 base64url characters). Not printable, not reflectable, not `Codable`, not `Equatable`. The module stores it in the Keychain only.

```swift
public struct DeviceCredential: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  public init?(validating raw: String)           // nil unless raw wholly matches PushLimits.deviceCredentialPattern
  public func revealForAuthorization() -> String // the only read: the Bearer header and the Keychain write
  public var description: String { get }          // always "<redacted>"
  public var debugDescription: String { get }     // always "<redacted>"
  public var customMirror: Mirror { get }         // no children
}
```

### `DeviceID`

The non-secret device id the server assigns at redemption: `dev_` plus 11 base64url characters. Shown in Diagnostics.

```swift
public struct DeviceID: Hashable, Codable, Sendable, CustomStringConvertible {
  public let rawValue: String
  public init?(validating raw: String)            // nil unless raw wholly matches PushLimits.deviceIDPattern
  public init(from decoder: any Decoder) throws   // a mismatch throws .dataCorrupted naming no value
  public func encode(to encoder: any Encoder) throws
  public var description: String { get }          // rawValue
}
```

**Example:**
```swift
import PulseKit

let id = DeviceID(validating: "dev_AAAAAAAAAAA")                       // placeholder id
let credential = DeviceCredential(validating: String(repeating: "A", count: 43))   // placeholder, never a real value
print(credential.map(String.init(describing:)) ?? "invalid")          // <redacted>
```

---

## PulseKit Push: models

### Enumerations

| Type | Cases | Unknown wire value |
|---|---|---|
| `PushEnvironment: String, CaseIterable, Sendable, Hashable, Codable` | `sandbox`, `production` | No fallback. In a response (as `OpenEnum`) it means "needs refresh"; an unknown value is never sent |
| `PushSeverity: String, ContractFallback, Codable` | `critical`, `warning`, `info`, `unknown` | `.unknown` (`contractFallback`) |
| `PushAlertStatus: String, ContractFallback, Codable` | `firing`, `resolved` | `.firing` (`contractFallback`) |
| `PushKind: String, CaseIterable, Sendable, Hashable, Codable` | `alert`, `summary`, `test` | No fallback; handled as an unknown kind |
| `PushInterruptionLevel: String, ContractFallback, Codable` | `passive`, `active`, `timeSensitive = "time-sensitive"` | `.active` (`contractFallback`). Diagnostics only |
| `PushCategory: String, CaseIterable, Sendable, Hashable, Codable` | `alertFiring`, `alertResolved`, `alertSummary`, `test` (raw values `PULSE_ALERT_FIRING`, …) | No category |
| `PushTargetScreen: String, ContractFallback, Codable` | `alert`, `alerts`, `home` | `.home` (`contractFallback`) |

### `NotificationPreferences`

Per-severity switches (`PushPreferences` on the wire). All three are required. The server applies them, so a muted severity never reaches the phone; `unknown` severities filter as `warning` on the server.

```swift
public struct NotificationPreferences: Codable, Sendable, Equatable, Hashable {
  public var critical: Bool
  public var warning: Bool   // also alerts with an unknown severity
  public var info: Bool
  public init(critical: Bool, warning: Bool, info: Bool)
  public static let defaults: NotificationPreferences   // all on; a new pairing starts here
}
```

### Request bodies

Both request types declare only validating initialisers, so a request cannot exist with an unchecked value. Validation runs before any I/O, and no error case carries input text.

```swift
public enum PushRequestValidationError: Error, Sendable, Equatable {
  case tokenFormat               // pairing token does not match PushLimits.pairTokenPattern
  case displayName               // empty after trimming, over 64 UTF-8 bytes, or outside the display-name class
  case apnsToken                 // APNs token hex does not match PushLimits.apnsTokenPattern
  case bodyTooLarge(bytes: Int)  // encoded body over PushLimits.requestBodyBytes
}

/// Body of POST /api/push/pairings/redeem.
public struct PairingRedeemRequest: Encodable, Sendable {
  public let token: String         // never logged
  public let displayName: String   // trimmed; what is stored and sent
  /// token is not trimmed; displayName is trimmed, not normalised. Throws .tokenFormat, .displayName or
  /// .bodyTooLarge(bytes:), checked in that order.
  public init(validatingToken token: String, displayName: String) throws(PushRequestValidationError)
}

/// Body of PUT /api/push/device. Every field is required; the request replaces all three on the server.
public struct DeviceRegistrationRequest: Encodable, Sendable {
  public let apnsToken: String               // lowercase hex, 64–200 characters; never logged in full
  public let environment: PushEnvironment
  public let preferences: NotificationPreferences
  /// Renders the token as lowercase hex. Throws .apnsToken (for example empty or over 100 bytes) or .bodyTooLarge.
  public init(apnsToken: Data, environment: PushEnvironment, preferences: NotificationPreferences)
    throws(PushRequestValidationError)
}
```

### Responses

```swift
/// 201 response to a redemption. Its fields are internal: it is converted at once and never returned to callers.
public struct PairingRedeemResponse: Decodable, Sendable

/// What a redemption returns. Built internally from a validated 201 body.
public struct PairingRedemption: Sendable {
  public let credential: DeviceCredential
  public let deviceID: DeviceID
}

/// 200 response to a registration or refresh.
public struct DeviceRegistrationResponse: Decodable, Sendable {
  public let deviceId: String                         // compared with the stored id by the caller
  public let environment: OpenEnum<PushEnvironment>   // .unknown means the stored registration needs a refresh
  public let preferences: NotificationPreferences     // what the server now applies
  public let seenAt: WireTimestamp                    // ISO-8601 UTC, kept as a string
}
```

---

## PulseKit Push: payload

The APNs JSON body as the app receives it in `userInfo`. Unknown members are ignored at every level, and every enumerated field is an `OpenEnum`, so an unknown value never fails decoding. Values are raw and untrusted; `PayloadInterpreter` does the semantic validation.

```swift
public struct PushPayload: Decodable, Sendable {
  public let aps: PushAPS
  public let pulse: PulsePushInfo?   // optional so a payload missing `pulse` still decodes as far as `aps`
}

public struct PushAPS: Decodable, Sendable {
  public let alert: PushAlertText
  public let category: OpenEnum<PushCategory>?
  public let interruptionLevel: OpenEnum<PushInterruptionLevel>?   // JSON key "interruption-level"
  public let sound: String?                                       // present only when audible ("default")
  public let badge: Int?                                          // absent: the badge is left unchanged
}

public struct PushAlertText: Decodable, Sendable {
  public let title: String   // ≤ PushLimits.titleBytes on the wire
  public let body: String    // ≤ PushLimits.bodyBytes on the wire
}

public struct PulsePushInfo: Decodable, Sendable {
  public let v: Int                        // 1 in contract 1.x; another value is decoded, not rejected
  public let kind: OpenEnum<PushKind>
  public let collapseId: String?           // equal to apns-collapse-id; nil only for test
  public let target: PushTarget
  public let alert: PushAlertInfo?         // present iff kind == alert
  public let summary: PushSummaryInfo?     // present iff kind == summary
}

public struct PushTarget: Decodable, Sendable {
  public let screen: OpenEnum<PushTargetScreen>
  public let fingerprint: String?          // only when screen == alert; untrusted
}

public struct PushAlertInfo: Decodable, Sendable {
  public let fingerprint: String           // 16 lowercase hex on the wire; untrusted
  public let status: OpenEnum<PushAlertStatus>
  public let severity: OpenEnum<PushSeverity>
}

public struct PushSummaryInfo: Decodable, Sendable {
  public let group: String                 // "g-" + 16 hex characters
  public let firing: Int
  public let resolved: Int
  public let severity: OpenEnum<PushSeverity>?   // nil when no firing alert was newly notified
}
```

---

## PulseKit Push: limits

### `PushLimits`

Push patterns and limits, mirrored from the contract's push constants and limits table. A source-guard test asserts each literal equals its source. The patterns are computed properties (a `Regex` is not assumed `Sendable`); callers use the `is…` predicates, which run `wholeMatch`, so a trailing newline never satisfies `$`.

| Member | Value |
|---|---|
| `public static var pairTokenPattern: Regex<Substring>` | `^[A-Za-z0-9_-]{22}$` |
| `public static var deviceCredentialPattern: Regex<Substring>` | `^[A-Za-z0-9_-]{43}$` |
| `public static var deviceIDPattern: Regex<Substring>` | `^dev_[A-Za-z0-9_-]{11}$` |
| `public static var apnsTokenPattern: Regex<Substring>` | `^[0-9a-f]{64,200}$` |
| `public static var fingerprintPattern: Regex<Substring>` | `^[0-9a-f]{16}$` |
| `public static let displayNameBytes` | `64` |
| `public static let requestBodyBytes` | `4096` |
| `public static let payloadBytes` | `4096` |
| `public static let titleBytes` | `128` |
| `public static let bodyBytes` | `512` |
| `public static let apnsTokenMaxChars` | `200` |
| `public static let badgeAlertCap` | `1024` |

```swift
public static func isPairToken(_ s: String) -> Bool
public static func isDeviceCredential(_ s: String) -> Bool
public static func isDeviceID(_ s: String) -> Bool
public static func isAPNsToken(_ s: String) -> Bool
public static func isFingerprint(_ s: String) -> Bool
/// One scalar of the display-name class: a Unicode letter (L*), a Unicode number (N*), or one of
/// space ' ’ . - _ ( ) #.
public static func isDisplayNameScalar(_ s: Unicode.Scalar) -> Bool
/// An already-trimmed name: 1…displayNameBytes UTF-8 bytes and every scalar allowed.
public static func isValidDisplayName(_ name: String) -> Bool
```

**Example:**
```swift
import PulseKit

PushLimits.isFingerprint("0123456789abcdef")     // true
PushLimits.isFingerprint("0123456789abcdef\n")   // false
PushLimits.isValidDisplayName("Ops phone (2)")   // true
```

### Related PulseKit members outside `Push/`

These live elsewhere in PulseKit and are used by the push code:

| Member | Value and use |
|---|---|
| `Timing.pushWriteTimeout` | 10 s: redeem, PUT and DELETE |
| `Timing.apnsTokenWait` | 5 s: how long a registration waits for the APNs token |
| `Timing.tapReadinessHold` | 1.5 s: how long `PendingResponseBuffer` holds a cold-launch tap |
| `Timing.pushActivationRefresh` | 24 h: an activation refreshes when the last success is older |
| `Timing.pushBackgroundRefresh` | 24 h: earliest-begin floor for the background refresh |
| `KnownCapability.push` | `"push"`: the handshake capability that enables the feature |
| `APIErrorCode` | `pairingRefused`, `deviceCapReached`, `rateLimited`, `pushUnavailable`, `methodNotAllowed`, `unauthorized` are the codes `RefusalMapping` matches |
