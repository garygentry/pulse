import Foundation
import Observation
import SwiftUI
import AppShell
import ConnectionStore
import PulseKit

// MARK: - App version

/// The app's marketing version and build number. Shared by `DiagnosticsView` and Settings' About section.
public struct AppVersionInfo: Sendable, Hashable {
  /// `CFBundleShortVersionString`, e.g. `0.1.0`.
  public let version: String
  /// `CFBundleVersion`, e.g. `1`.
  public let build: String

  public init(version: String, build: String) {
    self.version = version
    self.build = build
  }

  /// Read from `Bundle.main.infoDictionary`. A missing key reads as `"?"`, never crashes.
  public static var main: AppVersionInfo { AppVersionInfo(infoDictionary: Bundle.main.infoDictionary) }

  /// Reads both keys from an Info.plist dictionary; a missing, empty or non-string value reads as `"?"`.
  init(infoDictionary: [String: Any]?) {
    func value(_ key: String) -> String {
      guard let text = infoDictionary?[key] as? String, !text.isEmpty else { return "?" }
      return text
    }
    self.init(version: value("CFBundleShortVersionString"), build: value("CFBundleVersion"))
  }

  /// `"0.1.0 (1)"`.
  public var displayString: String { "\(version) (\(build))" }
}

// MARK: - Strings

/// Diagnostics' resource bundle and display strings. Each member is a literal-key initialiser call so string
/// extraction fills `Localizable.xcstrings`.
enum DiagnosticsStrings {
  static var bundle: LocalizedStringResource.BundleDescription { .atURL(Bundle.module.bundleURL) }

  static var title: LocalizedStringResource {
    LocalizedStringResource("diagnostics.title", defaultValue: "Diagnostics", bundle: bundle,
                            comment: "Diagnostics screen title.")
  }
  static var appHeader: LocalizedStringResource {
    LocalizedStringResource("diagnostics.app.header", defaultValue: "This app", bundle: bundle,
                            comment: "Section header: facts about the installed app.")
  }
  static var appVersion: LocalizedStringResource {
    LocalizedStringResource("diagnostics.app.version", defaultValue: "App version", bundle: bundle,
                            comment: "Row label: app version and build.")
  }
  static var appContract: LocalizedStringResource {
    LocalizedStringResource("diagnostics.app.contract", defaultValue: "Requires contract", bundle: bundle,
                            comment: "Row label: the contract version this app requires.")
  }
  static var serverHeader: LocalizedStringResource {
    LocalizedStringResource("diagnostics.server.header", defaultValue: "Active server", bundle: bundle,
                            comment: "Section header: the active server.")
  }
  static var serverNone: LocalizedStringResource {
    LocalizedStringResource("diagnostics.server.none", defaultValue: "No active server", bundle: bundle,
                            comment: "Shown instead of the server section when no server is active.")
  }
  static var serverName: LocalizedStringResource {
    LocalizedStringResource("diagnostics.server.name", defaultValue: "Server", bundle: bundle,
                            comment: "Row label: the active server's nickname.")
  }
  static var serverHandshake: LocalizedStringResource {
    LocalizedStringResource("diagnostics.server.handshake", defaultValue: "Handshake", bundle: bundle,
                            comment: "Row label: the last handshake result.")
  }
  static var serverContract: LocalizedStringResource {
    LocalizedStringResource("diagnostics.server.contract", defaultValue: "Server contract", bundle: bundle,
                            comment: "Row label: the contract version the server speaks.")
  }
  static var serverCheckedAt: LocalizedStringResource {
    LocalizedStringResource("diagnostics.server.checkedAt", defaultValue: "Checked", bundle: bundle,
                            comment: "Row label: when the last handshake happened.")
  }
  static var serverCapabilities: LocalizedStringResource {
    LocalizedStringResource("diagnostics.server.capabilities", defaultValue: "Capabilities", bundle: bundle,
                            comment: "Row label: the server's advertised capabilities.")
  }
  static var stateHeader: LocalizedStringResource {
    LocalizedStringResource("diagnostics.state.header", defaultValue: "Connection", bundle: bundle,
                            comment: "Section header: connection state.")
  }
  static var stateCurrent: LocalizedStringResource {
    LocalizedStringResource("diagnostics.state.current", defaultValue: "State", bundle: bundle,
                            comment: "Row label: the current connection state.")
  }
  static var stateDetail: LocalizedStringResource {
    LocalizedStringResource("diagnostics.state.detail", defaultValue: "Detail", bundle: bundle,
                            comment: "Row label: detail for the current connection state.")
  }
  static var stateDuration: LocalizedStringResource {
    LocalizedStringResource("diagnostics.state.duration", defaultValue: "In this state for", bundle: bundle,
                            comment: "Row label: how long the connection has been in its state.")
  }
  static var stateNonPulse: LocalizedStringResource {
    LocalizedStringResource("diagnostics.state.nonPulse",
                            defaultValue: "The server responded with an authentication or non-Pulse page",
                            bundle: bundle, comment: "State detail when the server answered with a non-Pulse page.")
  }
  static var stateServerStarting: LocalizedStringResource {
    LocalizedStringResource("diagnostics.state.serverStarting", defaultValue: "Server is starting", bundle: bundle,
                            comment: "State detail while the server reports it is not ready.")
  }
  static var retry: LocalizedStringResource {
    LocalizedStringResource("diagnostics.retry", defaultValue: "Retry now", bundle: bundle,
                            comment: "Button: retry the connection now.")
  }
  static var retryAnnouncement: LocalizedStringResource {
    LocalizedStringResource("diagnostics.retry.announcement", defaultValue: "Retrying", bundle: bundle,
                            comment: "VoiceOver announcement after Retry now.")
  }
  static var errorHeader: LocalizedStringResource {
    LocalizedStringResource("diagnostics.error.header", defaultValue: "Last error", bundle: bundle,
                            comment: "Section header: the last connection error.")
  }
  static var errorCase: LocalizedStringResource {
    LocalizedStringResource("diagnostics.error.case", defaultValue: "Kind", bundle: bundle,
                            comment: "Row label: the error kind (technical identifier).")
  }
  static var errorCause: LocalizedStringResource {
    LocalizedStringResource("diagnostics.error.cause", defaultValue: "Cause", bundle: bundle,
                            comment: "Row label: the error cause (technical text).")
  }
  static var valueNone: LocalizedStringResource {
    LocalizedStringResource("diagnostics.value.none", defaultValue: "None", bundle: bundle,
                            comment: "Value shown when there is nothing to show.")
  }
  static var valueUnknown: LocalizedStringResource {
    LocalizedStringResource("diagnostics.value.unknown", defaultValue: "Unknown", bundle: bundle,
                            comment: "Value shown when a value is not known.")
  }
  static var readFailuresHeader: LocalizedStringResource {
    LocalizedStringResource("diagnostics.readFailures.header", defaultValue: "Recent read failures", bundle: bundle,
                            comment: "Section header: recent read failures; each row below shows technical identifiers.")
  }
  static var readFailureHistory: LocalizedStringResource {
    LocalizedStringResource("diagnostics.readFailures.history", defaultValue: "history", bundle: bundle,
                            comment: "Label beside a technical source identifier, marking it as a history read.")
  }
  static var readFailureScreen: LocalizedStringResource {
    LocalizedStringResource("diagnostics.readFailures.screen", defaultValue: "Screen", bundle: bundle,
                            comment: "Label beside a technical screen identifier in a read failure row.")
  }
  static var redacted: LocalizedStringResource {
    LocalizedStringResource("diagnostics.redacted", defaultValue: "‹address›", bundle: bundle,
                            comment: "Replaces a server address in diagnostic text.")
  }
}

// MARK: - Snapshot

/// Everything the diagnostics screen shows, as plain values. Pure; built by `make` so tests need no store.
struct DiagnosticsSnapshot: Equatable, Sendable {
  struct Handshake: Equatable, Sendable {
    let presentation: StatusPresentation
    /// `ContractVersion.description`, or `nil` when the session carried none.
    let serverContract: String?
    let checkedAt: Date
  }

  struct ErrorSummary: Equatable, Sendable {
    /// The `PulseError` case name, a verbatim technical identifier (`unreachable`, `decoding`, …).
    let caseName: String
    /// The cause, address-redacted. Verbatim technical text; empty hides the row.
    let cause: String
  }

  let appVersion: AppVersionInfo
  /// `ContractRequirement.headerValue`, e.g. `1.0`.
  let requiredContract: String
  /// `nil` when there is no active server.
  let serverNickname: String?
  let handshake: Handshake?
  /// Sorted, deduplicated capability names; empty shows "None".
  let capabilities: [String]
  let statePresentation: StatusPresentation?
  /// A redacted detail for `serverUnhealthy` and `loading(serverStarting: true)`; otherwise `nil`.
  let stateDetail: String?
  /// `now - stateSince`, clamped to ≥ 0; `nil` when `stateSince` is `nil`.
  let timeInState: Duration?
  let lastError: ErrorSummary?
  /// Recent current-view and history read failures for the active server, in the order given to `make`
  /// (newest first). Defaulted so the memberwise initialiser keeps its earlier shape.
  var readFailures: [ReadFailureRow] = []

  static func make(
    version: AppVersionInfo, requirement: ContractRequirement,
    active: SavedServer?, savedHosts: [String], capabilities: [ServerCapability],
    state: ConnectionState?, stateSince: Date?, lastError: PulseError?, now: Date,
    redactedToken: String, readFailures: [ReadFailureLog.Entry] = []
  ) -> DiagnosticsSnapshot {
    func redact(_ text: String) -> String {
      ServerAddressRedactor.redact(text, knownHosts: savedHosts, token: redactedToken)
    }
    let handshake = active?.lastHandshake.map {
      Handshake(presentation: $0.presentation, serverContract: $0.contract?.description, checkedAt: $0.at)
    }
    let error = lastError.map { error in
      let parts = error.diagnosticParts
      return ErrorSummary(caseName: parts.caseName, cause: redact(parts.cause))
    }
    return DiagnosticsSnapshot(
      appVersion: version,
      requiredContract: requirement.headerValue,
      serverNickname: active?.nickname,
      handshake: handshake,
      capabilities: active == nil ? [] : Array(Set(capabilities)).sorted(),
      statePresentation: state?.presentation,
      stateDetail: state.flatMap(Self.detail(for:)).map(redact),
      timeInState: stateSince.map { .seconds(max(0, now.timeIntervalSince($0))) },
      lastError: error,
      readFailures: readFailures.map { entry in
        let parts = entry.error.diagnosticParts
        return ReadFailureRow(
          id: entry.source.key,
          source: { switch entry.source { case .view(let view): view.rawValue; case .history(let key): key } }(),
          isHistory: { if case .history = entry.source { true } else { false } }(),
          screen: entry.screen, caseName: parts.caseName, cause: redact(parts.cause), at: entry.at)
      })
  }

  /// The detail line for states that carry one.
  static func detail(for state: ConnectionState) -> String? {
    switch state {
    case .serverUnhealthy(.bundle(let kind, let message)): "\(kind): \(message)"
    case .serverUnhealthy(.api(let code, let message)): "\(code): \(message)"
    case .serverUnhealthy(.decoding): "decoding"
    case .serverUnhealthy(.nonPulse): String(localized: DiagnosticsStrings.stateNonPulse)
    case .loading(serverStarting: true): String(localized: DiagnosticsStrings.stateServerStarting)
    case .loading, .live, .stale, .unreachable, .certificateNotTrusted, .incompatible: nil
    }
  }
}

extension DiagnosticsSnapshot {
  /// One "Recent read failures" row. Technical text only.
  struct ReadFailureRow: Equatable, Sendable, Identifiable {
    /// `ReadFailureLog.Source.key`, e.g. `view.alerts`, `history.host.cpu.utilization`.
    let id: String
    /// What failed: the view raw value (`alerts`) or the history key (`host.cpu.utilization`, `alerts`, `checks`).
    let source: String
    /// `true` for history sources, so the row can say "history".
    let isHistory: Bool
    /// The screen id as recorded.
    let screen: String
    /// `PulseError.diagnosticParts.caseName`, the same names "Last error" uses (`unreachable`, `server`, …).
    let caseName: String
    /// `diagnosticParts.cause`, address-redacted; empty hides the cause line.
    let cause: String
    let at: Date
  }
}

// MARK: - Error parts

extension PulseError {
  /// `(caseName, cause)` before redaction. Both are technical text, never translated.
  var diagnosticParts: (caseName: String, cause: String) {
    switch self {
    case .unreachable(let cause): ("unreachable", cause.rawValue)
    case .timeout: ("timeout", "")
    case .certificateUntrusted: ("certificateUntrusted", "")
    case .nonPulse(.redirect(let status)): ("nonPulse", "redirect \(status)")
    case .nonPulse(.unauthorized(let status)): ("nonPulse", "unauthorized \(status)")
    case .nonPulse(.notJSON(let contentType)): ("nonPulse", "notJSON \(contentType ?? "none")")
    case .notReady: ("notReady", "NOT_READY")
    case .server(let status, let code, let message, let retryAfter, _):
      ("server", "\(status) \(code.rawValue): \(message)"
        + (retryAfter.map { " retryAfter=\($0.components.seconds)s" } ?? ""))
    case .bundle(let kind, let message): ("bundle", "\(kind.rawValue): \(message)")
    case .decoding(let diagnostics): ("decoding", diagnostics.description)
    case .incompatible(let compatibility): ("incompatible", compatibility.fixtureName)
    case .cancelled: ("cancelled", "")
    }
  }
}

// MARK: - Redactor

/// Removes server addresses from diagnostic text before display.
enum ServerAddressRedactor {
  /// Replaces every `scheme://…` run up to whitespace (trailing sentence punctuation kept); every saved host (case-insensitive, whole token, with any `:port`); every
  /// bracketed or bare IPv6 literal; every IPv4 dotted quad (each with an optional `:port`). Each match becomes
  /// `token`. Idempotent as long as `token` itself contains no address.
  static func redact(_ text: String, knownHosts: [String], token: String) -> String {
    var result = replace(urlPattern, in: text, with: token)
    let hosts = Set(knownHosts.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased() })
      .filter { !$0.isEmpty }
      .sorted { $0.count > $1.count }   // longest first, so a host never leaves a suffix of a longer one behind
    for host in hosts {
      let escaped = NSRegularExpression.escapedPattern(for: host)
      let pattern = "(?<![A-Za-z0-9.\\-])\(escaped)(?::[0-9]+)?(?![A-Za-z0-9\\-]|\\.[A-Za-z0-9])"
      result = replace(pattern, in: result, with: token, options: [.caseInsensitive])
    }
    result = replace(bracketedIPv6Pattern, in: result, with: token)
    result = replace(bareIPv6Pattern, in: result, with: token, accept: isIPv6)
    result = replace(ipv4Pattern, in: result, with: token)
    return result
  }

  private static let urlPattern = "[A-Za-z][A-Za-z0-9+.\\-]*://\\S*[^\\s.,;:!?)'\"]"
  private static let bracketedIPv6Pattern = "\\[[0-9A-Fa-f:.%A-Za-z]*:[0-9A-Fa-f:.%A-Za-z]*\\](?::[0-9]+)?"
  private static let bareIPv6Pattern = "(?<![0-9A-Za-z:.])[0-9A-Fa-f]{0,4}(?::[0-9A-Fa-f]{0,4}){2,7}(?:\\.[0-9]{1,3}){0,3}(?![0-9A-Za-z:])"
  private static let ipv4Pattern = "(?<![0-9A-Za-z.])(?:[0-9]{1,3}\\.){3}[0-9]{1,3}(?::[0-9]+)?(?![0-9A-Za-z]|\\.[0-9])"

  /// A bare candidate is IPv6 only when it is compressed (`::`) or has all eight groups, which keeps times such as
  /// `10:30:05` intact.
  private static func isIPv6(_ candidate: Substring) -> Bool {
    let head = candidate.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).first ?? candidate
    if head.contains("::") { return true }
    return head.split(separator: ":", omittingEmptySubsequences: false).count == 8
      || (candidate.contains(".") && head.split(separator: ":", omittingEmptySubsequences: false).count == 7)
  }

  private static func replace(_ pattern: String, in text: String, with token: String,
                              options: NSRegularExpression.Options = [],
                              accept: (Substring) -> Bool = { _ in true }) -> String {
    guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return text }
    let ns = text as NSString
    var output = ""
    var cursor = 0
    for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
      guard let range = Range(match.range, in: text), accept(text[range]) else { continue }
      output += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
      output += token
      cursor = match.range.location + match.range.length
    }
    output += ns.substring(from: cursor)
    return output
  }
}

// MARK: - Model

/// Builds diagnostics snapshots from the store. Owned by `DiagnosticsView`.
@MainActor @Observable
final class DiagnosticsModel {
  private let store: ConnectionStore
  private let version: AppVersionInfo
  private let requirement: ContractRequirement

  init(store: ConnectionStore, version: AppVersionInfo, requirement: ContractRequirement = .current) {
    self.store = store
    self.version = version
    self.requirement = requirement
  }

  /// The current snapshot, with `timeInState` computed against `now`.
  func snapshot(now: Date) -> DiagnosticsSnapshot {
    let active = store.active
    return DiagnosticsSnapshot.make(
      version: version, requirement: requirement,
      active: active,
      savedHosts: store.servers.compactMap { $0.baseURL.host(percentEncoded: false) },
      capabilities: active.map { store.capabilities(of: $0.id) } ?? [],
      state: store.state, stateSince: store.stateSince, lastError: store.lastError, now: now,
      redactedToken: String(localized: DiagnosticsStrings.redacted),
      readFailures: store.readFailures.newestFirst)
  }

  /// Whether Retry is offered (there is an active server).
  var canRetry: Bool { store.active != nil }

  /// Operator retry, then a VoiceOver announcement.
  func retry() {
    store.retry()
    AccessibilityNotification.Announcement(String(localized: DiagnosticsStrings.retryAnnouncement)).post()
  }
}
