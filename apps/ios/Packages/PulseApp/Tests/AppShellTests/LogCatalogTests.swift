import Foundation
import PulseTestSupport
import Testing

/// Source scan of every structured log entry in the shipped modules against the observability catalog.
///
/// Protection set: logger calls (`<…log|Log|logger|Logger>.<level>(` and `Logger.pulse(.<category>).<level>(`) in
/// `PulseKit`, `ConnectionStore`, `AppShell`, `Onboarding`, `DebugSupport`, `Diagnostics`, `Settings`,
/// `Monitoring`, `Notifications`, `GlanceCore`, `StatusUI`, `GlanceWidgetsUI` and `Glance`, and in the `PulseWidgets`
/// and `PulseNotificationService` extensions. `GlanceCore` and `StatusUI` are expected to hold no logger call.
/// Checked: the literal starts with a catalogued event name; every catalogued event is emitted (Debug-only events
/// under `#if DEBUG`); the logger's category matches the catalog when it is resolvable in the file; every
/// interpolation carries `privacy:`; addresses are never `.public`; connect-link extras and claimed parameters
/// never reach a logger; idempotency keys, activity tokens, device credentials, notes and rationale never reach a
/// logger either, whatever their `privacy:`.
/// Non-goals: `PulseMock` and `pulse-mock` (developer tooling, never shipped); field names after the event name;
/// loggers passed in as parameters (their category is not checked); messages built outside the call.
@Suite("Log catalog", .tags(.sourceScan))
struct LogCatalogTests {
  struct Event: Sendable, CustomStringConvertible {
    let name: String
    let category: String
    let debugOnly: Bool
    init(_ name: String, _ category: String, debugOnly: Bool = false) {
      self.name = name
      self.category = category
      self.debugOnly = debugOnly
    }
    var description: String { name }
  }

  /// The catalogued events.
  static let catalog: [Event] = [
    .init("state.transition", "connection"),
    .init("connection.retry", "connection"),
    .init("connection.scene-phase", "connection"),
    .init("connection.path-change", "connection"),
    .init("handshake.start", "handshake"),
    .init("handshake.outcome", "handshake"),
    .init("stream.open", "stream"),
    .init("stream.closed", "stream"),
    .init("stream.reconnect", "stream"),
    .init("stream.retry-floor", "stream"),
    .init("client.request", "client"),
    .init("client.error", "client"),
    .init("decode.failure", "client"),
    .init("store.load", "store"),
    .init("store.corrupt-record", "store"),
    .init("store.load.failed", "store"),
    .init("removal.participant.reentry", "store"),
    .init("store.mutation", "store"),
    .init("store.removal-cleanup", "store"),
    .init("store.attachment-error", "store"),
    .init("add.result", "onboarding"),
    .init("link.rejected", "onboarding"),
    .init("link.unclaimed-parameter", "onboarding"),
    .init("link.claimed-handoff", "onboarding"),
    .init("link.claim-misuse", "onboarding"),
    .init("scan.permission", "onboarding"),
    .init("route.received", "routing"),
    .init("route.failed", "routing"),
    .init("route.switch", "routing"),
    .init("route.pending.held", "routing"),
    .init("route.presentation.stuck", "routing"),
    .init("shell.section.missing", "routing"),
    .init("debug.mock-allowance", "store", debugOnly: true),
    .init("debug.state-override", "store", debugOnly: true),
    .init("monitoring.read.failed", "monitoring"),
    .init("monitoring.history.failed", "monitoring"),
    .init("monitoring.route.rejected", "monitoring"),
    .init("push.store.fault", "notifications"),
    .init("push.locate.duplicate", "notifications"),
    .init("push.bg.submit", "notifications"),
    .init("push.bg.run", "notifications"),
    .init("push.register.outcome", "notifications"),
    .init("push.revoked", "notifications"),
    .init("push.capability", "notifications"),
    .init("push.unregister.outcome", "notifications"),
    .init("push.generation.drop", "notifications"),
    .init("push.pair.outcome", "notifications"),
    .init("push.pair.claimed", "notifications"),
    .init("push.permission", "notifications"),
    .init("push.payload.decode", "notifications"),
    .init("push.category.duplicateAction", "notifications"),
    .init("push.tap", "notifications"),
    .init("push.badge.correct", "notifications"),
    .init("push.apns.token", "notifications"),
    .init("push.apns.failed", "notifications"),
    .init("push.entry.refill", "notifications"),
    .init("push.action.deferred", "notifications"),
    .init("push.action.unclaimed", "notifications"),
    .init("push.action.capExpired", "notifications"),
    .init("glance.group.unavailable", "glance"),
    .init("glance.group.read.ignored", "glance"),
    .init("glance.group.delete.failed", "glance"),
    .init("glance.hint.updated", "glance"),
    .init("glance.hint.persist.failed", "glance"),
    .init("glance.group.write.failed", "glance"),
    .init("glance.mirror.published", "glance"),
    .init("glance.handshake.oneshot", "glance"),
    .init("glance.group.container", "glance"),
    .init("glance.write.outcome", "glance"),
    .init("glance.write.reread.failed", "glance"),
    .init("glance.notice.posted", "glance"),
    .init("glance.notice.postFailed", "glance"),
    .init("glance.notice.repostSkipped", "glance"),
    .init("glance.action.received", "glance"),
    .init("glance.action.outcome", "glance"),
    .init("glance.notice.route", "glance"),
    .init("glance.widget.timeline.built", "glance"),
    .init("glance.widget.cache.writeFailed", "glance"),
    .init("glance.widget.fetch.started", "glance"),
    .init("glance.widget.fetch.finished", "glance"),
    .init("glance.widget.record.writeFailed", "glance"),
    .init("glance.route.glance", "glance"),
    .init("glance.route.onboarding.showing", "glance"),
    .init("glance.la.follow.started", "glance"),
    .init("glance.la.follow.failed", "glance"),
    .init("glance.la.follow.request-failed", "glance"),
    .init("glance.la.token.reput-failed", "glance"),
    .init("glance.la.follow.limit-prompt", "glance"),
    .init("glance.la.unfollow", "glance"),
    .init("glance.la.unfollow.delete-failed", "glance"),
    .init("glance.la.unfollow.no-credential", "glance"),
    .init("glance.la.ended-externally", "glance"),
    .init("glance.la.end-all", "glance"),
    .init("glance.la.reconcile", "glance"),
    .init("glance.la.ack", "glance"),
    .init("glance.la.intent.invalid", "glance"),
    .init("glance.la.intent.no-handler", "glance"),
  ]

  /// Implementation-detail events beyond the catalog: invariant faults, cleanup failures and stream internals. Same
  /// rules; listed so a new name is a deliberate decision.
  static let supplementary: [Event] = [
    .init("glance.snapshot.written", "glance"),
    .init("glance.nse.received", "glance"),
    .init("glance.widget.fetch.throttled", "glance"),
    .init("client.cancelled", "client"),
    .init("client.transport_refused", "client"),
    .init("stream.connect", "stream"),
    .init("stream.cancelled", "stream"),
    .init("stream.forward", "stream"),
    .init("stream.forward.ignored", "stream"),
    .init("stream.ignored", "stream"),
    .init("stream.refused", "stream"),
    .init("store.repair.write-failed", "store"),
    .init("store.sweep.failed", "store"),
    .init("route.registry.duplicate", "routing"),
    .init("route.registry.invalid-path", "routing"),
    .init("shell.section.duplicate", "routing"),
    .init("debug.argument.ignored", "store", debugOnly: true),
    .init("debug.reset", "store", debugOnly: true),
    .init("debug.reset.failed", "store", debugOnly: true),
    .init("debug.state-override.ignored", "store", debugOnly: true),
    .init("debug.sticky.save-failed", "store", debugOnly: true),
  ]

  static let scannedDirectories = [
    "Packages/PulseKit/Sources/PulseKit",
    "Packages/PulseApp/Sources/ConnectionStore",
    "Packages/PulseApp/Sources/AppShell",
    "Packages/PulseApp/Sources/Onboarding",
    "Packages/PulseApp/Sources/DebugSupport",
    "Packages/PulseApp/Sources/Diagnostics",
    "Packages/PulseApp/Sources/Settings",
    "Packages/PulseApp/Sources/Monitoring",
    "Packages/PulseApp/Sources/Notifications",
    "Packages/PulseKit/Sources/GlanceCore",
    "Packages/PulseApp/Sources/StatusUI",
    "Packages/PulseApp/Sources/Glance",
    "Packages/PulseApp/Sources/GlanceWidgetsUI",
    "PulseWidgets",
    "PulseNotificationService",
  ]

  static let categories: Set<String> = [
    "connection", "handshake", "stream", "client", "store", "onboarding", "routing", "monitoring",
    "notifications", "glance",
  ]

  // MARK: Scanner

  /// One logger call found in source.
  struct Call: Sendable {
    let path: String
    let line: Int
    /// The receiver expression, e.g. `log`, `self.logger` or `Logger.pulse(.store)`.
    let receiver: String
    /// The text between the call's parentheses.
    let arguments: String
    let underDebug: Bool

    var location: String { "\(path):\(line)" }

    /// The event name: the first token of the leading string literal, or `nil` when the call has no literal.
    var eventName: String? {
      let trimmed = arguments.drop { $0.isWhitespace }
      guard trimmed.first == "\"" else { return nil }
      let body = trimmed.drop { $0 == "\"" }.drop { $0.isWhitespace }
      let name = body.prefix { !$0.isWhitespace && $0 != "\"" && $0 != "\\" }
      return name.isEmpty ? nil : String(name)
    }

    /// The category when the receiver is `Logger.pulse(.<category>)`.
    var directCategory: String? {
      guard let match = receiver.firstMatch(of: /Logger\.pulse\(\.(\w+)\)/) else { return nil }
      return String(match.output.1)
    }

    /// The bare receiver name (`self.logger` → `logger`).
    var receiverName: String { String(receiver.split(separator: ".").last ?? Substring(receiver)) }
  }

  static var callStart: Regex<(Substring, Substring)> {
    /((?:Logger\.pulse\(\.\w+\))|(?:[\w?.]*(?:log|Log|logger|Logger)))\.(?:debug|info|notice|error|fault|warning|trace|critical|log)\(/
  }

  static var binding: Regex<(Substring, Substring, Substring)> {
    /\b(\w+)(?:\s*:\s*Logger)?\s*(?:=|\{)\s*Logger\.pulse\(\.(\w+)\)/
  }

  /// Every logger call in `text`, with whether it sits inside an active `#if DEBUG` branch.
  static func calls(in text: String, path: String) -> [Call] {
    let debugLines = debugLineSet(text)
    var result: [Call] = []
    for match in text.matches(of: callStart.wordBoundaryKind(.simple)) {
      var depth = 1
      var index = match.range.upperBound
      while index < text.endIndex, depth > 0 {
        switch text[index] {
        case "(": depth += 1
        case ")": depth -= 1
        default: break
        }
        index = text.index(after: index)
      }
      let end = depth == 0 ? text.index(before: index) : index
      let line = text[..<match.range.lowerBound].reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
      result.append(Call(path: path, line: line, receiver: String(match.output.1),
                         arguments: String(text[match.range.upperBound..<end]),
                         underDebug: debugLines.contains(line)))
    }
    return result
  }

  /// Line numbers inside a `#if DEBUG` branch (nested `#if`s inherit it; `#else` of `#if DEBUG` leaves it).
  static func debugLineSet(_ text: String) -> Set<Int> {
    var stack: [Bool] = []   // per open #if: is this branch the DEBUG branch?
    var lines: Set<Int> = []
    for (offset, raw) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
      let line = raw.trimmingCharacters(in: .whitespaces)
      if line.hasPrefix("#if") {
        stack.append(line == "#if DEBUG" || line.hasPrefix("#if DEBUG "))
      } else if line.hasPrefix("#elseif") || line.hasPrefix("#else") {
        if !stack.isEmpty { stack[stack.count - 1] = false }
      } else if line.hasPrefix("#endif") {
        _ = stack.popLast()
      }
      if stack.contains(true) { lines.insert(offset + 1) }
    }
    return lines
  }

  /// Receiver name → category for `name = Logger.pulse(.c)` / `name: Logger { Logger.pulse(.c) }` in `text`. A
  /// name bound to two categories in one file is left out.
  static func bindings(in text: String) -> [String: String] {
    var found: [String: Set<String>] = [:]
    for match in text.matches(of: binding) {
      found[String(match.output.1), default: []].insert(String(match.output.2))
    }
    return found.compactMapValues { $0.count == 1 ? $0.first : nil }
  }

  /// The body of every `\( … )` interpolation in `arguments`.
  static func interpolations(in arguments: String) -> [String] {
    var result: [String] = []
    var search = arguments.startIndex
    while let start = arguments.range(of: "\\(", range: search..<arguments.endIndex) {
      var depth = 1
      var index = start.upperBound
      while index < arguments.endIndex, depth > 0 {
        switch arguments[index] {
        case "(": depth += 1
        case ")": depth -= 1
        default: break
        }
        index = arguments.index(after: index)
      }
      result.append(String(arguments[start.upperBound..<(depth == 0 ? arguments.index(before: index) : index)]))
      search = index
    }
    return result
  }

  static var addressLike: Regex<Substring> { /(?i)baseURL|host|\burl\b|URL\b|absoluteString|address/ }

  static let forbiddenFragments = [
    "extras", "SecretParameter", "revealForRedemption" + "(",
    "idempotencyKey", "IdempotencyKey", "retryKey", "activityToken", "pushTokenUpdates", "DeviceCredential",
    "userText", "rationale:", "note:", "X-Pulse-Device", "x-pulse-device",
  ]

  /// Every rule violation in one file, given the known event names.
  static func violations(in text: String, path: String, known: [String: Event]) -> [String] {
    let bound = bindings(in: text)
    var found: [String] = []
    for call in calls(in: text, path: path) {
      guard let name = call.eventName else {
        found.append("\(call.location): logger call has no leading event literal")
        continue
      }
      guard let event = known[name] else {
        found.append("\(call.location): '\(name)' is not a catalogued event")
        continue
      }
      if let category = call.directCategory ?? bound[call.receiverName], category != event.category {
        found.append("\(call.location): '\(name)' logged on \(category), catalog says \(event.category)")
      }
      if event.debugOnly, !call.underDebug {
        found.append("\(call.location): Debug-only '\(name)' outside #if DEBUG")
      }
      for fragment in forbiddenFragments where call.arguments.contains(fragment) {
        found.append("\(call.location): logger call mentions \(fragment)")
      }
      for interpolation in interpolations(in: call.arguments) {
        if !interpolation.contains("privacy:") {
          found.append("\(call.location): interpolation without privacy: \(interpolation)")
        } else if interpolation.contains(addressLike), interpolation.contains(".public"),
                  !interpolation.contains(".scheme") {
          found.append("\(call.location): address interpolated as public: \(interpolation)")
        }
      }
    }
    return found
  }

  static func scanAll() throws -> [Call] {
    try scannedDirectories.flatMap { directory in
      try SourceTree.swiftFiles(under: directory).flatMap { calls(in: $0.text, path: $0.path) }
    }
  }

  static var knownEvents: [String: Event] {
    Dictionary(uniqueKeysWithValues: (catalog + supplementary).map { ($0.name, $0) })
  }

  /// Every `glance.*` event name, written out so that adding or renaming one is a deliberate decision.
  static let glanceEventNames: [String] = [
    // App process.
    "glance.group.container",
    "glance.group.unavailable",
    "glance.group.write.failed",
    "glance.group.read.ignored",
    "glance.group.delete.failed",
    "glance.mirror.published",
    "glance.snapshot.written",
    "glance.hint.persist.failed",
    "glance.hint.updated",
    "glance.handshake.oneshot",
    "glance.write.outcome",
    "glance.write.reread.failed",
    "glance.action.received",
    "glance.action.outcome",
    "glance.notice.posted",
    "glance.notice.postFailed",
    "glance.notice.repostSkipped",
    "glance.notice.route",
    "glance.route.glance",
    "glance.route.onboarding.showing",
    "glance.la.follow.started",
    "glance.la.follow.failed",
    "glance.la.follow.request-failed",
    "glance.la.follow.limit-prompt",
    "glance.la.token.reput-failed",
    "glance.la.unfollow",
    "glance.la.unfollow.delete-failed",
    "glance.la.unfollow.no-credential",
    "glance.la.ended-externally",
    "glance.la.end-all",
    "glance.la.reconcile",
    "glance.la.ack",
    // Widgets and Live Activity intents.
    "glance.widget.timeline.built",
    "glance.widget.fetch.started",
    "glance.widget.fetch.finished",
    "glance.widget.fetch.throttled",
    "glance.widget.cache.writeFailed",
    "glance.widget.record.writeFailed",
    "glance.la.intent.invalid",
    "glance.la.intent.no-handler",
    // Notification service extension.
    "glance.nse.received",
  ]

  /// The `debug`-level glance events, which are implementation detail.
  static let glanceDebugLevelNames: Set<String> = [
    "glance.snapshot.written", "glance.widget.fetch.throttled", "glance.nse.received",
  ]

  // MARK: Tests

  @Test("The catalog has unique names and known categories")
  func catalogIsWellFormed() {
    let names = (Self.catalog + Self.supplementary).map(\.name)
    #expect(Set(names).count == names.count)
    for event in Self.catalog + Self.supplementary {
      #expect(Self.categories.contains(event.category), "\(event.name): \(event.category)")
      #expect(event.name.contains("."), "\(event.name) is not namespaced")
    }
  }

  @Test("The glance rows are exactly the documented glance events")
  func glanceRowsMatchTheSpecTables() {
    let rows = (Self.catalog + Self.supplementary).filter { $0.name.hasPrefix("glance.") || $0.category == "glance" }
    #expect(Set(Self.glanceEventNames).count == Self.glanceEventNames.count)
    let names = Set(rows.map(\.name))
    let expected = Set(Self.glanceEventNames)
    #expect(names == expected, "extra: \(names.subtracting(expected)), missing: \(expected.subtracting(names))")
    for row in rows { #expect(row.category == "glance", "\(row.name): \(row.category)") }
    let supplementary = Set(Self.supplementary.map(\.name).filter { $0.hasPrefix("glance.") })
    #expect(supplementary == Self.glanceDebugLevelNames)
  }

  @Test("Every logger call follows the catalog and the privacy rules")
  func sourcesFollowCatalog() throws {
    var count = 0
    for directory in Self.scannedDirectories {
      for file in try SourceTree.swiftFiles(under: directory) {
        count += Self.calls(in: file.text, path: file.path).count
        for violation in Self.violations(in: file.text, path: file.path, known: Self.knownEvents) {
          Issue.record(Comment(rawValue: violation))
        }
      }
    }
    #expect(count > 50, "the scanner found only \(count) logger calls")
  }

  @Test("Every catalogued event is emitted", arguments: catalog)
  func eventIsEmitted(_ event: Event) throws {
    let calls = try Self.scanAll().filter { $0.eventName == event.name }
    #expect(!calls.isEmpty, "\(event.name) is never logged")
    if event.debugOnly {
      #expect(calls.contains { $0.underDebug }, "\(event.name) is not logged under #if DEBUG")
    }
  }

  @Test("Every supplementary event is still emitted", arguments: supplementary)
  func supplementaryIsEmitted(_ event: Event) throws {
    #expect(try Self.scanAll().contains { $0.eventName == event.name }, "\(event.name) is listed but never logged")
  }

  // MARK: Scanner self-tests

  static let badSample = """
    import OSLog
    struct Sample {
      private let log = Logger.pulse(.stream)
      func run(url: URL, link: ConnectLink, secret: SecretParameter) {
        log.info("free prose here")
        log.info("store.load servers=\\(1, privacy: .public)")
        Logger.pulse(.client).info("route.failed error=\\(2, privacy: .public)")
        log.info("stream.open url=\\(url.absoluteString, privacy: .public)")
        log.info("stream.open count=\\(3)")
        log.info("stream.open extras=\\(link.extras, privacy: .private)")
        log.info("stream.open kind=\\(SecretParameter.self, privacy: .public)")
        log.info("stream.open pair=\\(secret.\(["revealForRedemption", "()"].joined()), privacy: .private)")
        Logger.pulse(.glance).info("glance.write.outcome key=\\(key.idempotencyKey, privacy: .private)")
        logger.notice(\"""
          debug.state-override state=\\(4, privacy: .public)
          \""")
      }
    }
    """

  @Test("The scanner flags every bad sample")
  func scannerFlagsBadSample() {
    let found = Self.violations(in: Self.badSample, path: "Sample.swift", known: Self.knownEvents)
    let expected = [
      "Sample.swift:5: 'free' is not a catalogued event",
      "Sample.swift:6: 'store.load' logged on stream, catalog says store",
      "Sample.swift:7: 'route.failed' logged on client, catalog says routing",
      "Sample.swift:8: address interpolated as public: url.absoluteString, privacy: .public",
      "Sample.swift:9: interpolation without privacy: 3",
      "Sample.swift:10: logger call mentions extras",
      "Sample.swift:11: logger call mentions SecretParameter",
      "Sample.swift:12: logger call mentions revealForRedemption(",
      "Sample.swift:13: logger call mentions idempotencyKey",
      "Sample.swift:14: Debug-only 'debug.state-override' outside #if DEBUG",
    ]
    for line in expected { #expect(found.contains(line), "missing: \(line)\nfound: \(found)") }
    #expect(found.count == expected.count, "\(found)")
  }

  @Test("The scanner accepts a clean sample, including Debug-only events under #if DEBUG")
  func scannerAcceptsCleanSample() {
    let sample = """
      private let log = Logger.pulse(.store)
      func run(url: URL) {
        log.notice("store.mutation op=\\(1, privacy: .public) address=\\(url.absoluteString, privacy: .private)")
        #if DEBUG
        log.notice("debug.state-override state=\\(2, privacy: .public)")
        #else
        log.notice("store.load servers=0")
        #endif
        Logger.pulse(.client).fault("client.transport_refused scheme=\\(url.scheme ?? "", privacy: .public)")
      }
      """
    #expect(Self.violations(in: sample, path: "Clean.swift", known: Self.knownEvents).isEmpty)
    let calls = Self.calls(in: sample, path: "Clean.swift")
    #expect(calls.map(\.underDebug) == [false, true, false, false])
    #expect(calls.map(\.eventName) == ["store.mutation", "debug.state-override", "store.load", "client.transport_refused"])
  }
}
