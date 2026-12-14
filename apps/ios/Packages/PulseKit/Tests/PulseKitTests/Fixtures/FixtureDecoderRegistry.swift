import Foundation
@testable import PulseKit
import PulseMock

/// Why one fixture-index case failed. `description` is the test-failure message and names the fix.
enum FixtureCheckFailure: Error, Equatable, CustomStringConvertible {
  /// No decoder for this (operation, kind), and the operation is not deferred.
  case unmodelledOperation(operation: String, kind: String)
  /// `kind` is not a `FixtureKind` this build knows.
  case unknownKind(String)
  /// The index entry lacks a field its kind requires (`client`, `expectedOutcome`, `rejection`).
  case missingIndexField(field: String, entry: String)
  /// `expect: accept` but decoding failed.
  case decodeFailed(entry: String, reason: String)
  /// `expect: reject` but decoding succeeded.
  case acceptedButShouldReject(entry: String)
  /// The decision or validation result differs from the index.
  case outcomeMismatch(entry: String, expected: String, actual: String)
  /// The fixture file disagrees with its own index entry.
  case fixtureFileMismatch(entry: String, field: String)
  /// An `unknown-enum-<group>` fixture decoded but no unknown value of that group was observed.
  case unknownEnumNotObserved(entry: String, group: String)
  /// An `unknown-enum-<group>` fixture names a group with no probe mapping.
  case unknownEnumGroupUnmapped(entry: String, group: String)
  /// The SSE parse differs from the transcript oracle.
  case transcriptMismatch(entry: String, detail: String)

  var description: String {
    switch self {
    case let .unmodelledOperation(op, kind):
      "unmodelled contract operation '\(op)' (kind \(kind)): add a decoder to FixtureDecoderRegistry, or, only for an operation a later feature owns, add it to deferredOperations"
    case let .unknownKind(k):
      "unknown fixture kind '\(k)' in contract/index.json: extend FixtureKind and FixtureDecoderRegistry"
    case let .missingIndexField(f, e): "\(e): index entry has no '\(f)'"
    case let .decodeFailed(e, r): "\(e): expected accept, decoding failed: \(r)"
    case let .acceptedButShouldReject(e): "\(e): expected reject, but it decoded"
    case let .outcomeMismatch(e, x, a): "\(e): expected '\(x)', got '\(a)'"
    case let .fixtureFileMismatch(e, f): "\(e): fixture file field '\(f)' disagrees with the index"
    case let .unknownEnumNotObserved(e, g):
      "\(e): no unknown value of group '\(g)' was decoded; a known case may be swallowing it"
    case let .unknownEnumGroupUnmapped(e, g): "\(e): enum group '\(g)' has no entry in UnknownEnumProbe.groups"
    case let .transcriptMismatch(e, d): "\(e): SSE parse differs from the transcript oracle: \(d)"
    }
  }
}

/// Dispatches each `contract/index.json` entry to the assertion for its kind and operation.
enum FixtureDecoderRegistry {
  /// Operations whose fixtures are deliberately not modelled. Empty: every push key is modelled by
  /// `PushFixtureCheck`. Kept so a future deferral stays visible and checked.
  static let deferredOperations: Set<String> = []

  /// What a passing case did.
  enum Disposition: Equatable, Sendable { case verified, deferred }

  typealias PayloadDecoder = @Sendable (Data) throws -> Any

  /// The payload type of each modelled read operation.
  static let responseDecoders: [ContractOperation: PayloadDecoder] = [
    .session: decoder(SessionPayload.self),
    .overview: decoder(OverviewSnapshotV2.self),
    .alerts: decoder(AlertsPayload.self),
    .estate: decoder(EstatePayload.self),
    .timeline: decoder(TimelinePayload.self),
    .estateHistory: decoder(HistoryPayload.self),
    .targetHistory: decoder(HistoryPayload.self),
    .alertHistory: decoder(IntervalHistoryPayload.self),
    .checkHistory: decoder(EndpointHistoryPayload.self),
    .acknowledge: decoder(MutationSuccess<SetAckResult>.self),
    .removeAcknowledgement: decoder(MutationSuccess<RemoveAckResult>.self),
    .createSilence: decoder(MutationSuccess<CreateSilenceResult>.self),
    .expireSilence: decoder(MutationSuccess<ExpireSilenceResult>.self),
  ]

  /// Operations whose `error` fixtures decode as an error body: every modelled read, plus `GET /api/*`. The four
  /// mutations decode theirs as `MutationFixtureCheck.Refusal` instead.
  static let errorOperations: Set<ContractOperation> =
    Set(responseDecoders.keys.filter { !$0.isMutation }).union([.anyAPI])

  /// The index operation key of the `parity` fixtures (not an HTTP operation).
  static let scopeParityOperation = "default-silence-scope"

  /// Runs the assertion for `entry`. Throws `FixtureCheckFailure` (or a `FixtureCatalogError` for a missing file).
  static func check(_ entry: FixtureEntry, in catalog: FixtureCatalog) throws -> Disposition {
    if deferredOperations.contains(entry.operation) { return .deferred }
    if entry.group.hasPrefix(PushFixtureCheck.groupPrefix) {
      try PushFixtureCheck.verify(entry, try catalog.data(for: entry))
      return .verified
    }
    guard let kind = entry.kind.known else { throw FixtureCheckFailure.unknownKind(entry.kind.rawValue) }
    let unmodelled = FixtureCheckFailure.unmodelledOperation(operation: entry.operation, kind: kind.rawValue)

    // Classify first: resolve the assertion for (kind, operation) and throw `unmodelled` before any file read, so an
    // unmodelled entry fails as unmodelled even when its fixture file is missing.
    let assertion: (Data) throws -> Void
    switch kind {
    case .response:
      guard let op = entry.contractOperation, let decode = responseDecoders[op] else { throw unmodelled }
      assertion = { data in
        if let value = try expectDecodes(entry, { try decode(data) }) {
          if op.isMutation { try MutationFixtureCheck.success(entry, data) }
          try UnknownEnumProbe.verify(entry, decoded: value)
        }
      }

    case .error where entry.contractOperation?.isMutation == true:
      assertion = { data in try MutationFixtureCheck.refusal(entry, data) }

    case .error:
      guard let op = entry.contractOperation, errorOperations.contains(op) else { throw unmodelled }
      assertion = { data in
        if let value = try expectDecodes(entry, { try decodeErrorBody(data) }) {
          try UnknownEnumProbe.verify(entry, decoded: value)
        }
      }

    case .event:
      guard entry.contractOperation == .events else { throw unmodelled }
      assertion = { data in
        if let value = try expectDecodes(entry, { try JSONDecoder().decode(LiveTick.self, from: data) }),
           let tick = value as? LiveTick {
          try UnknownEnumProbe.verifyViewIdentities(entry, tick: tick)
        }
      }

    case .stream:
      guard entry.contractOperation == .events else { throw unmodelled }
      assertion = { data in try TranscriptCheck.verify(entry, data) }

    case .handshake:
      guard entry.contractOperation == .handshake else { throw unmodelled }
      assertion = { data in try HandshakeCheck.verify(entry, data) }

    case .connectLink:
      guard entry.contractOperation == .connectLink else { throw unmodelled }
      assertion = { data in try ConnectLinkCheck.verify(entry, data) }

    case .request:
      guard let op = entry.contractOperation, op.isMutation else { throw unmodelled }
      assertion = { data in try MutationFixtureCheck.request(entry, op, data) }

    case .payload:
      throw unmodelled  // only the push groups carry payloads, and they are dispatched above

    case .parity:
      guard entry.operation == scopeParityOperation else { throw unmodelled }
      assertion = { data in try ScopeParityCheck.verify(entry, data) }
    }

    // Only a modelled entry reaches the read.
    try assertion(try catalog.data(for: entry))
    return .verified
  }

  // MARK: Helpers

  static func decoder<T: Decodable & SendableMetatype>(_: T.Type) -> PayloadDecoder {
    { data in try JSONDecoder().decode(T.self, from: data) }  // default strategies, as PulseClient uses
  }

  /// Decodes as the client's classifier would: a bundle error body when `code` has the bundle prefix.
  static func decodeErrorBody(_ data: Data) throws -> Any {
    struct CodeOnly: Decodable { let code: String }
    let code = try JSONDecoder().decode(CodeOnly.self, from: data).code
    return code.hasPrefix(bundleErrorCodePrefix)
      ? try JSONDecoder().decode(BundleErrorBody.self, from: data)
      : try JSONDecoder().decode(ErrorEnvelope.self, from: data)
  }

  /// Applies `expect`. Returns the decoded value for `accept`, `nil` for a correct `reject`.
  static func expectDecodes(_ entry: FixtureEntry, _ body: () throws -> Any) throws -> Any? {
    switch entry.expect {
    case .accept:
      do { return try body() } catch {
        throw FixtureCheckFailure.decodeFailed(entry: entry.description, reason: describe(error))
      }
    case .reject:
      if (try? body()) != nil { throw FixtureCheckFailure.acceptedButShouldReject(entry: entry.description) }
      return nil
    }
  }

  /// A value-free description of a decoding error: kind and coding path only (no fixture content).
  static func describe(_ error: any Error) -> String {
    func path(_ c: DecodingError.Context) -> String {
      c.codingPath.map { $0.intValue.map { "[\($0)]" } ?? ".\($0.stringValue)" }.joined()
    }
    switch error as? DecodingError {
    case .typeMismatch(let t, let c)?: return "typeMismatch(\(t)) at \(path(c))"
    case .valueNotFound(let t, let c)?: return "valueNotFound(\(t)) at \(path(c))"
    case .keyNotFound(let k, let c)?: return "keyNotFound(\(k.stringValue)) at \(path(c))"
    case .dataCorrupted(let c)?: return "dataCorrupted at \(path(c))"
    default: return String(describing: type(of: error))
    }
  }
}

// MARK: - Handshake

/// Each `handshake/*` file is `{client, expectedOutcome, session}`; the index entry carries `client` and
/// `expectedOutcome` too. The decision uses the entry's own `client` requirement, never `ContractRequirement.current`.
enum HandshakeCheck {
  struct File: Decodable { let client: ContractRequirement; let expectedOutcome: String; let session: SessionPayload }

  static func verify(_ entry: FixtureEntry, _ data: Data) throws {
    guard let client = entry.client else {
      throw FixtureCheckFailure.missingIndexField(field: "client", entry: entry.description)
    }
    guard let expected = entry.expectedOutcome else {
      throw FixtureCheckFailure.missingIndexField(field: "expectedOutcome", entry: entry.description)
    }
    guard let file = try FixtureDecoderRegistry.expectDecodes(entry, { try JSONDecoder().decode(File.self, from: data) })
            as? File else { return }
    guard file.client == client else {
      throw FixtureCheckFailure.fixtureFileMismatch(entry: entry.description, field: "client")
    }
    guard file.expectedOutcome == expected else {
      throw FixtureCheckFailure.fixtureFileMismatch(entry: entry.description, field: "expectedOutcome")
    }
    let outcome = Compatibility.decide(client: client, session: file.session)
    guard outcome.fixtureName == expected else {
      throw FixtureCheckFailure.outcomeMismatch(entry: entry.description, expected: expected, actual: outcome.fixtureName)
    }
  }
}

// MARK: - Connect link

/// The index supplies `expect` and `rejection`; the expected base URL comes from each fixture file's `baseUrl`.
/// Failure messages carry fixture names, scenarios and rejection names only, never the link's extra parameters.
enum ConnectLinkCheck {
  struct File: Decodable { let link: String; let expect: String; let baseUrl: String?; let rejection: String? }

  static func verify(_ entry: FixtureEntry, _ data: Data) throws {
    let file = try JSONDecoder().decode(File.self, from: data)
    guard file.expect == entry.expect.rawValue else {
      throw FixtureCheckFailure.fixtureFileMismatch(entry: entry.description, field: "expect")
    }
    switch (entry.expect, ConnectLink.parse(file.link)) {
    case (.accept, .success(let link)):
      guard let base = file.baseUrl else {
        throw FixtureCheckFailure.fixtureFileMismatch(entry: entry.description, field: "baseUrl")
      }
      guard link.baseURL.absoluteString == base else {
        throw FixtureCheckFailure.outcomeMismatch(
          entry: entry.description, expected: base, actual: link.baseURL.absoluteString)
      }
      guard AddressNormaliser.normaliseBase(base) == .success(link.baseURL) else {  // idempotence
        throw FixtureCheckFailure.outcomeMismatch(
          entry: entry.description, expected: "normaliseBase idempotent", actual: base)
      }
    case (.reject, .failure(let rejection)):
      guard let expected = entry.rejection else {
        throw FixtureCheckFailure.missingIndexField(field: "rejection", entry: entry.description)
      }
      if let fileRejection = file.rejection, fileRejection != expected {
        throw FixtureCheckFailure.fixtureFileMismatch(entry: entry.description, field: "rejection")
      }
      guard rejection.fixtureName == expected else {
        throw FixtureCheckFailure.outcomeMismatch(
          entry: entry.description, expected: expected, actual: rejection.fixtureName)
      }
    case (.accept, .failure(let r)):
      throw FixtureCheckFailure.outcomeMismatch(entry: entry.description, expected: "accept", actual: r.fixtureName)
    case (.reject, .success):
      throw FixtureCheckFailure.acceptedButShouldReject(entry: entry.description)
    }
  }
}

// MARK: - Stream transcript

/// The oracle for an SSE transcript comes from its bytes by a naive line scan, never from a per-scenario table.
///
/// Today the check proves the oracle's ticks decode as `LiveTick` and the transcript's `retry` equals the client's
/// default floor. The comparison against `SSEParser` under several feedings (whole, byte by byte, CRLF, CR and seeded
/// random chunkings) joins this check when the parser lands.
enum TranscriptCheck {
  /// What any conforming parser must report for a transcript.
  struct Oracle: Equatable, CustomStringConvertible {
    var ticks: [String] = []  // the `data` of each dispatched `event: tick` block
    var comments = 0  // `:` lines (heartbeats)
    var retries: [Int] = []  // `retry:` values in milliseconds
    var description: String { "ticks=\(ticks.count) comments=\(comments) retries=\(retries)" }
  }

  /// Naive scan: normalise line endings, split on blank lines. Only blocks followed by a blank line dispatch.
  /// Comments and `retry` count wherever they occur, as a parser reports them line by line.
  static func oracle(_ text: String) -> Oracle {
    let lf = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    var blocks = lf.components(separatedBy: "\n\n")
    let trailing = blocks.removeLast()  // text after the last blank line: never dispatched
    var o = Oracle()
    func scanLines(_ block: String, dispatch: Bool) {
      let lines = block.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
      o.comments += lines.filter { $0.hasPrefix(":") }.count
      o.retries += lines.compactMap { $0.hasPrefix("retry:") ? Int(field($0, "retry")) : nil }
      guard dispatch, lines.contains(where: { $0.hasPrefix("event:") && field($0, "event") == "tick" }) else { return }
      o.ticks.append(lines.filter { $0.hasPrefix("data:") }.map { field($0, "data") }.joined(separator: "\n"))
    }
    blocks.forEach { scanLines($0, dispatch: true) }
    scanLines(trailing, dispatch: false)
    return o
  }

  /// `name: value` → `value`, with exactly one optional leading space removed.
  static func field(_ line: String, _ name: String) -> String {
    var v = line.dropFirst(name.count + 1)
    if v.first == " " { v = v.dropFirst() }
    return String(v)
  }

  /// Runs `SSEParser` over `bytes`, cut at the given chunk sizes, and reduces its outputs to an `Oracle`.
  static func parse(_ bytes: [UInt8], chunks sizes: [Int]) -> Oracle {
    var parser = SSEParser()
    var o = Oracle(), index = 0
    for size in sizes where index < bytes.count {
      let end = min(bytes.count, index + min(size, bytes.count))
      for output in parser.feed(bytes[index..<end]) {
        switch output {
        case .event(let e) where e.type == "tick": o.ticks.append(e.data)
        case .event: break  // other event types yield nothing
        case .comment: o.comments += 1
        case .retry(let d): o.retries.append(Int((d / .milliseconds(1)).rounded()))
        }
      }
      index = end
    }
    return o
  }

  /// Whole, one byte at a time, and 100 seeded random chunkings.
  static func chunkings(count: Int) -> [[Int]] {
    var result: [[Int]] = [[Int.max], Array(repeating: 1, count: count)]
    for seed in UInt64(1)...100 {
      var rng = SeededRandomSource(seed: seed)
      var sizes: [Int] = [], total = 0
      while total < count { let s = Int.random(in: 1...64, using: &rng); sizes.append(s); total += s }
      result.append(sizes)
    }
    return result
  }

  static func verify(_ entry: FixtureEntry, _ data: Data) throws {
    let text = String(decoding: data, as: UTF8.self)
    let expected = oracle(text)
    // LF as written, rewritten as CRLF, and rewritten as CR.
    for variant in [text, text.replacingOccurrences(of: "\n", with: "\r\n"), text.replacingOccurrences(of: "\n", with: "\r")] {
      let bytes = Array(variant.utf8)
      for sizes in chunkings(count: bytes.count) {
        let got = parse(bytes, chunks: sizes)
        guard got == expected else {
          throw FixtureCheckFailure.transcriptMismatch(entry: entry.description, detail: "expected \(expected), got \(got)")
        }
      }
    }
    for tick in expected.ticks {
      do { _ = try JSONDecoder().decode(LiveTick.self, from: Data(tick.utf8)) } catch {
        throw FixtureCheckFailure.decodeFailed(entry: entry.description, reason: FixtureDecoderRegistry.describe(error))
      }
    }
    // Drift check: the client's default floor equals the transcripts' retry.
    if let retry = expected.retries.first, Timing.defaultRetryFloor != .milliseconds(retry) {
      throw FixtureCheckFailure.outcomeMismatch(
        entry: entry.description,
        expected: "Timing.defaultRetryFloor == \(retry) ms",
        actual: "\(Timing.defaultRetryFloor)")
    }
  }
}
