#if DEBUG
import Foundation
import OSLog
import PulseKit
import ConnectionStore

/// The debug launch arguments of this process. Debug builds only.
///
/// Read from `ProcessInfo.processInfo.arguments` (or the arguments a sticky launch saved), never through
/// `UserDefaults`.
public struct DebugLaunchArguments: Sendable, Equatable {
  public static let mockServerFlag = "-PulseDebugMockServer"
  public static let stateOverrideFlag = "-PulseDebugStateOverride"
  public static let stubScannerFlag = "-PulseStubScanner"
  public static let stubCameraPermissionFlag = "-PulseStubCameraPermission"
  public static let resetStateFlag = "-PulseResetState"
  /// `-PulseDebugTimelinePausedOffset <seconds>`: seeds each new monitoring session's paused Timeline window this far
  /// in the past, so UI tests can reach the out-of-history state without waiting. Debug only.
  public static let timelinePausedOffsetFlag = "-PulseDebugTimelinePausedOffset"
  /// `-PulseStubAPNsToken <hex>`: the stub registrar delivers this token instead of asking APNs. Lowercase hex, 64–200
  /// characters. Tests use the all-zero placeholder (64 × "0"); never a real token.
  public static let stubAPNsTokenFlag = "-PulseStubAPNsToken"
  /// `-PulseStubNotificationPermission <state>`: the notification permission the app reads and the outcome of its
  /// prompt. One of the `DebugNotificationPermission` raw values.
  public static let stubNotificationPermissionFlag = "-PulseStubNotificationPermission"
  /// `-PulseDebugInjectNotification <scenario>` (repeatable): posts that push-payload fixture as a local notification
  /// once the app has started.
  public static let injectNotificationFlag = "-PulseDebugInjectNotification"
  /// `-PulseDebugBGRefreshNow`: runs the background refresh handler once after start.
  public static let backgroundRefreshNowFlag = "-PulseDebugBGRefreshNow"
  /// `-PulseDebugStickyArguments`: keep this launch's debug arguments for the next launch that has none (a
  /// Springboard cold launch from a notification tap). See `DebugStickyArguments`.
  public static let stickyArgumentsFlag = "-PulseDebugStickyArguments"
  /// `-PulseDebugSeedPushStatus <statusKey>`: seeds the stored push records for one notification status key before
  /// notifications start. Checked here by syntax only; the Notifications seed rejects an unknown key.
  public static let seedPushStatusFlag = "-PulseDebugSeedPushStatus"
  /// `-PulseDebugDelayNotificationsStart <ms>`: the notifications coordinator's `start()` sleeps this many milliseconds
  /// (1...60000) before it marks readiness, so the tap readiness hold can expire and a pair link can arrive before
  /// readiness. Tests use 2000 (hold expiry); the not-ready audit uses 30000 (past the 10 s pairing readiness bound).
  public static let delayNotificationsStartFlag = "-PulseDebugDelayNotificationsStart"
  /// `-PulseDebugWrites <mode>` (repeatable): `available`, `denied:<reason>` or `latency:<ms>`. Sent to every debug
  /// mock's `/__mock/writes` control route before the mock is added. Availability: last valid wins. Latency: last
  /// valid wins. Independent of each other.
  public static let writesFlag = "-PulseDebugWrites"
  /// `-PulseDebugInjectAction <fixture> <action> [text]`: after start-up, posts the push-payload fixture as a local
  /// notification, then delivers `action` on it through the real notification-response path.
  public static let injectActionFlag = "-PulseDebugInjectAction"
  /// `-PulseDebugWidgetGallery`: the app shows the widget gallery instead of its root.
  public static let widgetGalleryFlag = "-PulseDebugWidgetGallery"
  /// `-PulseDebugLiveActivityUpdate <fixture>`: after start-up, applies the Live Activity payload fixture to the
  /// running activities locally, as an APNs push would.
  public static let liveActivityUpdateFlag = "-PulseDebugLiveActivityUpdate"

  /// Every debug flag name, in declaration order.
  public static let allFlags = [
    mockServerFlag, stateOverrideFlag, stubScannerFlag, stubCameraPermissionFlag, resetStateFlag,
    timelinePausedOffsetFlag, stubAPNsTokenFlag, stubNotificationPermissionFlag, injectNotificationFlag,
    backgroundRefreshNowFlag, stickyArgumentsFlag, seedPushStatusFlag, delayNotificationsStartFlag,
    writesFlag, injectActionFlag, widgetGalleryFlag, liveActivityUpdateFlag,
  ]

  /// Canonical `http://127.0.0.1:<port>` URLs, in argument order, de-duplicated.
  public let mockServers: [URL]
  /// The requested override, or `nil`.
  public let stateOverride: DebugStateOverride?
  /// The stub scanner payloads, in argument order. Empty means use the real scanner.
  public let stubScannerPayloads: [String]
  /// The raw `-PulseStubCameraPermission` value, or `nil`. Kept as a string: DebugSupport does not depend on
  /// Onboarding, so the app target maps it with `CameraPermission(rawValue:)` (an unknown value is ignored there).
  public let stubCameraPermission: String?
  /// `-PulseResetState` was present.
  public let resetState: Bool
  /// The parsed `-PulseDebugTimelinePausedOffset` offset, or `nil` when the flag is absent or refused.
  public let timelinePausedOffset: Duration?
  /// The `-PulseStubAPNsToken` hex (lowercase, 64–200 characters), or `nil`. Last valid one wins.
  public let stubAPNsTokenHex: String?
  /// The `-PulseStubNotificationPermission` value, or `nil` for the live permission. Last valid one wins.
  public let stubNotificationPermission: DebugNotificationPermission?
  /// The `-PulseDebugInjectNotification` scenarios, in argument order, duplicates kept.
  public let injectNotificationScenarios: [String]
  /// `-PulseDebugBGRefreshNow` was present.
  public let backgroundRefreshNow: Bool
  /// `-PulseDebugStickyArguments` was present.
  public let stickyArguments: Bool
  /// The `-PulseDebugSeedPushStatus` key (syntax-checked only), or `nil`. Last valid one wins.
  public let seedPushStatus: String?
  /// The `-PulseDebugDelayNotificationsStart` milliseconds (1...60000), or `nil`. Last valid one wins.
  public let delayNotificationsStartMs: Int?
  /// `-PulseDebugWrites`, merged over every occurrence. Empty when absent or all refused.
  public let writesMode: DebugWritesMode
  /// The last valid `-PulseDebugInjectAction`, or nil.
  public let injectAction: DebugActionInjection?
  /// `-PulseDebugWidgetGallery` was present.
  public let widgetGallery: Bool
  /// The last valid `-PulseDebugLiveActivityUpdate` scenario name, or nil.
  public let liveActivityUpdateScenario: String?
  /// Arguments that named a debug flag but were refused; each is logged once at launch.
  public let ignored: [IgnoredArgument]

  /// A refused debug argument.
  public struct IgnoredArgument: Sendable, Equatable {
    /// The debug flag as written (for example `-PulseDebugMockServer`).
    public let flag: String
    /// The value that followed the flag, or `nil` when it was missing.
    public let value: String?
    /// Why the argument was refused.
    public let reason: IgnoreReason

    public init(flag: String, value: String?, reason: IgnoreReason) {
      self.flag = flag
      self.value = value
      self.reason = reason
    }
  }

  /// Why a debug argument was refused.
  public enum IgnoreReason: String, Error, Sendable, Equatable {
    /// The flag was last, or followed by another `-` token.
    case missingValue
    /// Not parseable as a URL.
    case unparseable
    /// Scheme is not exactly `http`.
    case notHTTP
    /// Host is not a dotted-quad IPv4 literal in 127.0.0.0/8 (`localhost`, `::1` and every other host refused).
    case notLoopback
    /// No explicit port, or a port outside 1…65535.
    case missingPort
    /// User info, a non-root path, a query or a fragment.
    case extraComponents
    /// Not a `DebugStateOverride` name.
    case unknownState
    /// Not a positive whole number of seconds.
    case notPositiveSeconds
    /// Not lowercase hex of 64–200 characters (never lower-cased on the way in).
    case notAPNsToken
    /// Not a `DebugNotificationPermission` raw value.
    case unknownPermission
    /// Not a scenario name (`^[a-z0-9-]{1,64}$`).
    case invalidScenarioName
    /// Not a status key (`^[a-zA-Z]{1,32}$`).
    case unknownStatusKey
    /// The status-key flag was last, or followed by another `-` token.
    case missingStatusKey
    /// Not a decimal integer in 1...60000.
    case invalidDelay
    /// Not `available`, `denied:<reason>` or `latency:<ms>`.
    case invalidWritesMode
    /// `denied:` followed by neither a `DeviceWriteDenialCode` raw value nor `credential-not-received`.
    case unknownDenialReason
    /// `latency:` followed by anything other than 1…5 ASCII digits with a value in 0...60000.
    case invalidLatency
    /// The action identifier is missing or not in `DebugActionInjection.knownActions`.
    case unknownActionIdentifier
    /// The text has a control character other than "\n", or exceeds `DebugActionInjection.maxTextBytes`.
    case invalidActionText
  }

  /// Memberwise initialiser.
  public init(
    mockServers: [URL] = [],
    stateOverride: DebugStateOverride? = nil,
    stubScannerPayloads: [String] = [],
    stubCameraPermission: String? = nil,
    resetState: Bool = false,
    ignored: [IgnoredArgument] = [],
    timelinePausedOffset: Duration? = nil,
    stubAPNsTokenHex: String? = nil,
    stubNotificationPermission: DebugNotificationPermission? = nil,
    injectNotificationScenarios: [String] = [],
    backgroundRefreshNow: Bool = false,
    stickyArguments: Bool = false,
    seedPushStatus: String? = nil,
    delayNotificationsStartMs: Int? = nil,
    writesMode: DebugWritesMode = DebugWritesMode(),
    injectAction: DebugActionInjection? = nil,
    widgetGallery: Bool = false,
    liveActivityUpdateScenario: String? = nil
  ) {
    self.mockServers = mockServers
    self.stateOverride = stateOverride
    self.stubScannerPayloads = stubScannerPayloads
    self.stubCameraPermission = stubCameraPermission
    self.resetState = resetState
    self.ignored = ignored
    self.timelinePausedOffset = timelinePausedOffset
    self.stubAPNsTokenHex = stubAPNsTokenHex
    self.stubNotificationPermission = stubNotificationPermission
    self.injectNotificationScenarios = injectNotificationScenarios
    self.backgroundRefreshNow = backgroundRefreshNow
    self.stickyArguments = stickyArguments
    self.seedPushStatus = seedPushStatus
    self.delayNotificationsStartMs = delayNotificationsStartMs
    self.writesMode = writesMode
    self.injectAction = injectAction
    self.widgetGallery = widgetGallery
    self.liveActivityUpdateScenario = liveActivityUpdateScenario
  }

  /// Parses `arguments` (the first element, the executable path, is skipped). Never throws; refusals go to `ignored`.
  public static func parse(_ arguments: [String]) -> DebugLaunchArguments {
    var servers: [URL] = []
    var ignored: [IgnoredArgument] = []
    var override: DebugStateOverride?
    var stubs: [String] = []
    var cameraPermission: String?
    var reset = false
    var pausedOffset: Duration?
    var apnsToken: String?
    var permission: DebugNotificationPermission?
    var injects: [String] = []
    var bgRefresh = false
    var sticky = false
    var seedKey: String?
    var delayMs: Int?
    var writes = DebugWritesMode()
    var action: DebugActionInjection?
    var gallery = false
    var liveActivity: String?
    guard !arguments.isEmpty else { return DebugLaunchArguments() }
    var i = arguments.index(after: arguments.startIndex)  // skip argv[0]

    // Does not consume a following "-…" token.
    // `acceptingNegativeNumbers` lets a numeric flag read "-5" as its (refused) value rather than as a missing one.
    func value(after flag: String, acceptingNegativeNumbers: Bool = false,
               missing: IgnoreReason = .missingValue) -> String? {
      let next = arguments.index(after: i)
      guard next < arguments.endIndex,
            !arguments[next].hasPrefix("-")
              || (acceptingNegativeNumbers && arguments[next].dropFirst().first?.isASCII == true
                  && arguments[next].dropFirst().first?.isNumber == true)
      else {
        ignored.append(IgnoredArgument(flag: flag, value: nil, reason: missing))
        return nil
      }
      i = next
      return arguments[next]
    }

    while i < arguments.endIndex {
      switch arguments[i] {
      case mockServerFlag:
        if let raw = value(after: mockServerFlag) {
          switch loopbackMockURL(raw) {
          case .success(let url): if !servers.contains(url) { servers.append(url) }
          case .failure(let reason): ignored.append(IgnoredArgument(flag: mockServerFlag, value: raw, reason: reason))
          }
        }
      case stateOverrideFlag:
        if let raw = value(after: stateOverrideFlag) {
          if let parsed = DebugStateOverride(rawValue: raw) {
            override = parsed
          } else {
            ignored.append(IgnoredArgument(flag: stateOverrideFlag, value: raw, reason: .unknownState))
          }
        }
      case stubScannerFlag:
        if let raw = value(after: stubScannerFlag) { stubs.append(raw) }
      case stubCameraPermissionFlag:
        if let raw = value(after: stubCameraPermissionFlag) { cameraPermission = raw }
      case resetStateFlag:
        reset = true
      case timelinePausedOffsetFlag:
        if let raw = value(after: timelinePausedOffsetFlag, acceptingNegativeNumbers: true) {
          if let seconds = positiveSeconds(raw) {
            pausedOffset = .seconds(seconds)
          } else {
            pausedOffset = nil
            ignored.append(IgnoredArgument(flag: timelinePausedOffsetFlag, value: raw, reason: .notPositiveSeconds))
          }
        }
      case stubAPNsTokenFlag:
        if let raw = value(after: stubAPNsTokenFlag) {
          if PushLimits.isAPNsToken(raw) {
            apnsToken = raw
          } else {
            ignored.append(IgnoredArgument(flag: stubAPNsTokenFlag, value: raw, reason: .notAPNsToken))
          }
        }
      case stubNotificationPermissionFlag:
        if let raw = value(after: stubNotificationPermissionFlag) {
          if let parsed = DebugNotificationPermission(rawValue: raw) {
            permission = parsed
          } else {
            ignored.append(IgnoredArgument(flag: stubNotificationPermissionFlag, value: raw, reason: .unknownPermission))
          }
        }
      case injectNotificationFlag:
        if let raw = value(after: injectNotificationFlag) {
          if isScenarioName(raw) {
            injects.append(raw)
          } else {
            ignored.append(IgnoredArgument(flag: injectNotificationFlag, value: raw, reason: .invalidScenarioName))
          }
        }
      case backgroundRefreshNowFlag:
        bgRefresh = true
      case stickyArgumentsFlag:
        sticky = true
      case seedPushStatusFlag:
        if let raw = value(after: seedPushStatusFlag, missing: .missingStatusKey) {
          if isStatusKey(raw) {
            seedKey = raw
          } else {
            ignored.append(IgnoredArgument(flag: seedPushStatusFlag, value: raw, reason: .unknownStatusKey))
          }
        }
      case delayNotificationsStartFlag:
        if let raw = value(after: delayNotificationsStartFlag, acceptingNegativeNumbers: true) {
          if let ms = delayMilliseconds(raw) {
            delayMs = ms
          } else {
            ignored.append(IgnoredArgument(flag: delayNotificationsStartFlag, value: raw, reason: .invalidDelay))
          }
        }
      case writesFlag:
        if let raw = value(after: writesFlag) {
          switch writesValue(raw) {
          case .success(.availability(let availability)): writes.availability = availability
          case .success(.latency(let latency)): writes.latency = latency
          case .failure(let reason): ignored.append(IgnoredArgument(flag: writesFlag, value: raw, reason: reason))
          }
        }
      case injectActionFlag:
        guard let fixture = value(after: injectActionFlag) else { break }
        guard isScenarioName(fixture) else {
          ignored.append(IgnoredArgument(flag: injectActionFlag, value: fixture, reason: .invalidScenarioName))
          // Consume the action token too, so it is never read as a stray argument.
          let next = arguments.index(after: i)
          if next < arguments.endIndex, !arguments[next].hasPrefix("-") { i = next }
          break
        }
        guard let identifier = value(after: injectActionFlag, missing: .unknownActionIdentifier) else { break }
        guard DebugActionInjection.knownActions.contains(identifier) else {
          ignored.append(IgnoredArgument(flag: injectActionFlag, value: identifier, reason: .unknownActionIdentifier))
          break
        }
        var text: String?
        let next = arguments.index(after: i)
        if next < arguments.endIndex, !arguments[next].hasPrefix("-") {
          i = next
          text = arguments[next]
        }
        if let text, !DebugActionInjection.isValidText(text) {
          ignored.append(IgnoredArgument(flag: injectActionFlag, value: text, reason: .invalidActionText))
          break
        }
        action = DebugActionInjection(fixture: fixture, actionIdentifier: identifier, text: text)
      case widgetGalleryFlag:
        gallery = true
      case liveActivityUpdateFlag:
        if let raw = value(after: liveActivityUpdateFlag) {
          if isScenarioName(raw) {
            liveActivity = raw
          } else {
            ignored.append(IgnoredArgument(flag: liveActivityUpdateFlag, value: raw, reason: .invalidScenarioName))
          }
        }
      default:
        break  // every other argument is not ours
      }
      i = arguments.index(after: i)
    }
    return DebugLaunchArguments(
      mockServers: servers, stateOverride: override, stubScannerPayloads: stubs,
      stubCameraPermission: cameraPermission, resetState: reset, ignored: ignored,
      timelinePausedOffset: pausedOffset, stubAPNsTokenHex: apnsToken, stubNotificationPermission: permission,
      injectNotificationScenarios: injects, backgroundRefreshNow: bgRefresh, stickyArguments: sticky,
      seedPushStatus: seedKey, delayNotificationsStartMs: delayMs, writesMode: writes, injectAction: action,
      widgetGallery: gallery, liveActivityUpdateScenario: liveActivity)
  }

  /// One parsed `-PulseDebugWrites` value.
  enum WritesValue: Equatable {
    case availability(DebugWritesMode.Availability)
    case latency(Duration)
  }

  /// Parses one `-PulseDebugWrites` value: `available`, `denied:<reason>` or `latency:<ms>`.
  static func writesValue(_ raw: String) -> Result<WritesValue, IgnoreReason> {
    if raw == "available" { return .success(.availability(.available)) }
    if raw.hasPrefix("denied:") {
      let rest = String(raw.dropFirst("denied:".count))
      if rest == "credential-not-received" { return .success(.availability(.deviceBlockOmitted)) }
      guard let code = DeviceWriteDenialCode(rawValue: rest) else { return .failure(.unknownDenialReason) }
      return .success(.availability(.denied(code)))
    }
    if raw.hasPrefix("latency:") {
      let rest = raw.dropFirst("latency:".count)
      guard (1...5).contains(rest.utf8.count), rest.utf8.allSatisfy({ (0x30...0x39).contains($0) }),
            let ms = Int(rest), (0...60_000).contains(ms)
      else { return .failure(.invalidLatency) }
      return .success(.latency(.milliseconds(ms)))
    }
    return .failure(.invalidWritesMode)
  }

  /// `^[a-z0-9-]{1,64}$`: a push-payload fixture scenario name (index membership is checked at injection).
  static func isScenarioName(_ raw: String) -> Bool {
    (1...64).contains(raw.utf8.count)
      && raw.utf8.allSatisfy { (0x61...0x7A).contains($0) || (0x30...0x39).contains($0) || $0 == 0x2D }
  }

  /// `^[a-zA-Z]{1,32}$`: a status key, by syntax only.
  static func isStatusKey(_ raw: String) -> Bool {
    (1...32).contains(raw.utf8.count)
      && raw.utf8.allSatisfy { (0x61...0x7A).contains($0) || (0x41...0x5A).contains($0) }
  }

  /// A decimal integer written as 1…5 ASCII digits whose value is in 1...60000, or `nil`.
  static func delayMilliseconds(_ raw: String) -> Int? {
    guard (1...5).contains(raw.utf8.count), raw.utf8.allSatisfy({ (0x30...0x39).contains($0) }),
          let value = Int(raw), (1...60_000).contains(value)
    else { return nil }
    return value
  }

  /// A positive decimal integer written as 1…9 ASCII digits, or `nil`.
  static func positiveSeconds(_ raw: String) -> Int64? {
    guard (1...9).contains(raw.utf8.count), raw.utf8.allSatisfy({ (0x30...0x39).contains($0) }),
          let value = Int64(raw), value > 0
    else { return nil }
    return value
  }

  /// `parse(DebugStickyArguments.resolve(ProcessInfo.processInfo.arguments))`: an argument-less launch picks up the
  /// arguments a previous sticky launch saved.
  public static var current: DebugLaunchArguments {
    parse(DebugStickyArguments.resolve(ProcessInfo.processInfo.arguments))
  }

  /// Canonicalises a mock address to `http://127.0.0.1:<port>` form, or says why not.
  static func loopbackMockURL(_ raw: String) -> Result<URL, IgnoreReason> {
    guard let parts = URLComponents(string: raw), let scheme = parts.scheme else { return .failure(.unparseable) }
    guard scheme.lowercased() == "http" else { return .failure(.notHTTP) }
    guard parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
          parts.percentEncodedPath.isEmpty || parts.percentEncodedPath == "/"
    else { return .failure(.extraComponents) }
    guard let host = parts.host, isLoopbackIPv4Literal(host) else { return .failure(.notLoopback) }
    guard let port = parts.port, (1...65_535).contains(port) else { return .failure(.missingPort) }
    guard let url = URL(string: "http://\(host):\(port)") else { return .failure(.unparseable) }
    return .success(url)
  }

  /// Exactly four dot-separated decimal octets, each 0…255 with no leading zero (except "0"), the first being 127.
  static func isLoopbackIPv4Literal(_ host: String) -> Bool {
    let octets = host.split(separator: ".", omittingEmptySubsequences: false)
    guard octets.count == 4 else { return false }
    var values: [Int] = []
    for octet in octets {
      guard !octet.isEmpty, octet.count <= 3, octet.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
      guard octet == "0" || octet.first != "0" else { return false }
      guard let number = Int(octet), (0...255).contains(number) else { return false }
      values.append(number)
    }
    return values[0] == 127
  }

  /// `nil` when `mockServers` is empty; otherwise an allowance for exactly those `127.0.0.1:<port>` endpoints.
  public var transportAllowance: DebugTransportAllowance? {
    guard !mockServers.isEmpty else { return nil }
    return DebugTransportAllowance(loopbackEndpoints: Set(mockServers.compactMap { url in
      guard let host = url.host(), let port = url.port else { return nil }
      return DebugTransportAllowance.LoopbackEndpoint(host: host, port: port)
    }))
  }

  /// `.debug(allowance)` when there are mock servers, else `.httpsOnly`.
  public var transportPolicy: TransportPolicy {
    guard let allowance = transportAllowance else { return .httpsOnly }
    return .debug(allowance)
  }

  /// Logs every `ignored` entry once on the store category.
  public func logIgnored() {
    let logger = Logger.pulse(.store)
    for entry in ignored {
      logger.notice("""
        debug.argument.ignored flag=\(entry.flag, privacy: .public) \
        reason=\(entry.reason.rawValue, privacy: .public) value=\(entry.value ?? "", privacy: .private)
        """)
    }
  }
}

/// The `-PulseStubNotificationPermission` values. DebugSupport does not depend on Notifications, so the app target
/// maps these to its permission snapshot.
public enum DebugNotificationPermission: String, CaseIterable, Sendable, Equatable {
  /// Not yet asked. The stub prompt grants when asked.
  case notDetermined
  /// Authorized, every setting enabled.
  case granted
  /// Denied. The stub prompt is never shown.
  case denied
  /// Authorized, but lock screen, notification center and alert style all disabled (counts as off).
  case alertsOff
  /// Authorized, everything enabled except Time Sensitive (an informational note).
  case timeSensitiveOff
}
#endif
