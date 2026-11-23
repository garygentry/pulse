#if DEBUG
import Foundation
import OSLog
import PulseKit
import ConnectionStore

/// The debug launch arguments of this process. Debug builds only.
///
/// Read from `ProcessInfo.processInfo.arguments` only, never through `UserDefaults`.
public struct DebugLaunchArguments: Sendable, Equatable {
  public static let mockServerFlag = "-PulseDebugMockServer"
  public static let stateOverrideFlag = "-PulseDebugStateOverride"
  public static let stubScannerFlag = "-PulseStubScanner"
  public static let stubCameraPermissionFlag = "-PulseStubCameraPermission"
  public static let resetStateFlag = "-PulseResetState"
  /// `-PulseDebugTimelinePausedOffset <seconds>`: seeds each new monitoring session's paused Timeline window this far
  /// in the past, so UI tests can reach the out-of-history state without waiting. Debug only.
  public static let timelinePausedOffsetFlag = "-PulseDebugTimelinePausedOffset"

  /// Every debug flag name, in declaration order.
  public static let allFlags = [
    mockServerFlag, stateOverrideFlag, stubScannerFlag, stubCameraPermissionFlag, resetStateFlag,
    timelinePausedOffsetFlag,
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
  }

  /// Memberwise initialiser.
  public init(
    mockServers: [URL] = [],
    stateOverride: DebugStateOverride? = nil,
    stubScannerPayloads: [String] = [],
    stubCameraPermission: String? = nil,
    resetState: Bool = false,
    ignored: [IgnoredArgument] = [],
    timelinePausedOffset: Duration? = nil
  ) {
    self.mockServers = mockServers
    self.stateOverride = stateOverride
    self.stubScannerPayloads = stubScannerPayloads
    self.stubCameraPermission = stubCameraPermission
    self.resetState = resetState
    self.ignored = ignored
    self.timelinePausedOffset = timelinePausedOffset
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
    guard !arguments.isEmpty else { return DebugLaunchArguments() }
    var i = arguments.index(after: arguments.startIndex)  // skip argv[0]

    // Does not consume a following "-…" token.
    // `acceptingNegativeNumbers` lets a numeric flag read "-5" as its (refused) value rather than as a missing one.
    func value(after flag: String, acceptingNegativeNumbers: Bool = false) -> String? {
      let next = arguments.index(after: i)
      guard next < arguments.endIndex,
            !arguments[next].hasPrefix("-")
              || (acceptingNegativeNumbers && arguments[next].dropFirst().first?.isASCII == true
                  && arguments[next].dropFirst().first?.isNumber == true)
      else {
        ignored.append(IgnoredArgument(flag: flag, value: nil, reason: .missingValue))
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
      default:
        break  // every other argument is not ours
      }
      i = arguments.index(after: i)
    }
    return DebugLaunchArguments(
      mockServers: servers, stateOverride: override, stubScannerPayloads: stubs,
      stubCameraPermission: cameraPermission, resetState: reset, ignored: ignored,
      timelinePausedOffset: pausedOffset)
  }

  /// A positive decimal integer written as 1…9 ASCII digits, or `nil`.
  static func positiveSeconds(_ raw: String) -> Int64? {
    guard (1...9).contains(raw.utf8.count), raw.utf8.allSatisfy({ (0x30...0x39).contains($0) }),
          let value = Int64(raw), value > 0
    else { return nil }
    return value
  }

  /// `parse(ProcessInfo.processInfo.arguments)`.
  public static var current: DebugLaunchArguments { parse(ProcessInfo.processInfo.arguments) }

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
#endif
