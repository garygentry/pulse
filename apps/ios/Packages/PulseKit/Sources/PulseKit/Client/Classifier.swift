import Foundation

/// The outcome of classifying an HTTP response.
enum ResponseDisposition: Sendable, Equatable {
  /// 2xx with the expected media type: decode `body`. `etag` is the non-empty `ETag` header, if any.
  case success(body: Data, etag: String?, contentType: String?)
  /// 304 answering our `If-None-Match`.
  case notModified
  /// Any classified failure.
  case failure(PulseError)
}

/// Maps transport and HTTP outcomes to `PulseError`. Pure: no I/O, no logging, no clock (the current `Date` is
/// passed in).
///
/// The classification table, evaluated top to bottom, first match wins:
///
/// | Row | Input | Result |
/// |---|---|---|
/// | 1 | task cancelled, `CancellationError`, `URLError.cancelled` | `.cancelled` |
/// | 2 | `URLError.timedOut` | `.timeout` |
/// | 3 | TLS trust and handshake codes | `.certificateUntrusted` |
/// | 4 | DNS, connect, lost and offline codes | `.unreachable(cause)` |
/// | 4a | malformed-HTTP codes | `.nonPulse(.notJSON(contentType: nil))` |
/// | 4b | any other error | `.unreachable(.lost)` |
/// | 5a | 304 answering an `If-None-Match` | not modified |
/// | 5 | any other 3xx | `.nonPulse(.redirect(status:))` |
/// | 6 | 401, 403 | `.envelope` profile with a JSON `ErrorEnvelope` → `.server(status:code:message:retryAfter:reason:)`;
/// |   |          | otherwise `.nonPulse(.unauthorized(status:))` |
/// | 6b | 2xx when no body is expected (`.none`) | 204 → success, body ignored; other 2xx → `.nonPulse(.notJSON(contentType:))` |
/// | 7 | unexpected media type | `.nonPulse(.notJSON(contentType:))` |
/// | — | 2xx with the expected media type | decode |
/// | 8 | 503 `NOT_READY` | `.notReady` |
/// | 9 | 503 `ESTATE_BUNDLE_*` decoding as `BundleErrorBody` | `.bundle(kind:message:)` |
/// | 10 | any other non-2xx `ErrorEnvelope` | `.server(status:code:message:retryAfter:reason:)` |
/// | 10a | any other non-2xx JSON | `.nonPulse(.notJSON(contentType:))` |
/// | S | session 2xx with no non-null `authMode` | `.nonPulse(.notJSON(contentType:))` |
/// | 11 | 2xx that fails to decode | `.decoding(DecodingDiagnostics)` |
enum Classifier {
  /// Rows 1–4b. `taskIsCancelled` is `Task.isCancelled` read by the caller right after the throw.
  static func classify(transportError error: any Error, taskIsCancelled: Bool) -> PulseError {
    if taskIsCancelled || error is CancellationError { return .cancelled }                          // 1
    guard let urlError = error as? URLError else { return .unreachable(.lost) }                     // 4b
    switch urlError.code {
    case .cancelled:
      return .cancelled                                                                             // 1
    case .timedOut:
      return .timeout                                                                               // 2
    case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot,
         .serverCertificateNotYetValid, .secureConnectionFailed, .clientCertificateRequired:
      return .certificateUntrusted                                                                  // 3
    case .cannotFindHost, .dnsLookupFailed:
      return .unreachable(.dns)                                                                     // 4
    case .cannotConnectToHost:
      return .unreachable(connectFailureCause(urlError))                                            // 4
    case .networkConnectionLost:
      return .unreachable(.lost)                                                                    // 4
    case .notConnectedToInternet, .internationalRoamingOff, .dataNotAllowed:
      return .unreachable(.offline)                                                                 // 4
    case .badServerResponse, .cannotParseResponse, .cannotDecodeRawData, .cannotDecodeContentData,
         .dataLengthExceedsMaximum:
      return .nonPulse(.notJSON(contentType: nil))                                                  // 4a
    default:
      return .unreachable(.lost)                                                                    // 4b
    }
  }

  /// `.noRoute` when the underlying POSIX error is `EHOSTUNREACH` or `ENETUNREACH`, otherwise `.refused`.
  /// Reads error **codes** from `NSUnderlyingErrorKey` (domain `NSPOSIXErrorDomain`) or the CFNetwork stream
  /// error entries; never a message.
  static func connectFailureCause(_ error: URLError) -> UnreachableCause {
    let info = error.errorUserInfo
    var posix: Int32?
    if let underlying = info[NSUnderlyingErrorKey] as? NSError, underlying.domain == NSPOSIXErrorDomain {
      posix = Int32(truncatingIfNeeded: underlying.code)
    } else if let domain = info["_kCFStreamErrorDomainKey"] as? Int, domain == 1,      // kCFStreamErrorDomainPOSIX
              let code = info["_kCFStreamErrorCodeKey"] as? Int {
      posix = Int32(truncatingIfNeeded: code)
    }
    switch posix {
    case EHOSTUNREACH, ENETUNREACH: return .noRoute
    default: return .refused
    }
  }
}

// MARK: - HTTP responses (rows 5a–10a)

extension Classifier {
  /// Rows 5a–10a. `sentConditional` is whether `If-None-Match` was sent. `now` anchors an HTTP-date `Retry-After`.
  static func classify(response: HTTPURLResponse, body: Data, endpoint: Endpoint,
                       sentConditional: Bool, now: Date) -> ResponseDisposition {
    let status = response.statusCode
    let contentType = response.value(forHTTPHeaderField: "Content-Type")

    if status == 304 && sentConditional { return .notModified }                                     // 5a
    if (300...399).contains(status) { return .failure(.nonPulse(.redirect(status: status))) }      // 5
    if status == 401 || status == 403 {                                                             // 6
      // Decoded directly, not through classifyErrorBody, so a 401/403 never becomes .notReady or .bundle.
      if endpoint.authFailure == .envelope,
         mediaType(of: contentType) == ExpectedMediaType.json.successMediaType,
         let envelope = try? JSONDecoder().decode(ErrorEnvelope.self, from: body) {
        return .failure(.server(status: status, code: envelope.code, message: envelope.message,
                                retryAfter: parseRetryAfter(response.value(forHTTPHeaderField: "Retry-After"),
                                                            now: now),
                                reason: refusalReason(envelope)))
      }
      return .failure(.nonPulse(.unauthorized(status: status)))
    }

    let isSuccess = (200...299).contains(status)
    if endpoint.expects == .none, isSuccess {                                                       // 6b
      // A 204 succeeds whatever its Content-Type; a body the server should not send is discarded, never read.
      return status == 204
        ? .success(body: Data(), etag: nil, contentType: contentType)
        : .failure(.nonPulse(.notJSON(contentType: contentType)))
    }

    // Contract error bodies are always JSON, even for the stream operation. `expected` is nil only for `.none`,
    // and row 6b has already returned for a 2xx there.
    let expected = isSuccess ? endpoint.expects.successMediaType : ExpectedMediaType.json.successMediaType
    guard mediaType(of: contentType) == expected else {                                             // 7
      return .failure(.nonPulse(.notJSON(contentType: contentType)))
    }
    if isSuccess {
      let etag = response.value(forHTTPHeaderField: "ETag").flatMap { $0.isEmpty ? nil : $0 }
      return .success(body: body, etag: etag, contentType: contentType)
    }
    return .failure(classifyErrorBody(status: status, body: body, contentType: contentType,
                                      retryAfter: response.value(forHTTPHeaderField: "Retry-After"), now: now))
  }

  /// The media type of a `Content-Type` value: the part before `;`, trimmed, lower-cased. `nil` when absent.
  /// `application/json; charset=utf-8` → `application/json`.
  static func mediaType(of contentType: String?) -> String? {
    guard let contentType else { return nil }
    return contentType.split(separator: ";", maxSplits: 1).first
      .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
  }

  /// Rows 8–10a for a non-2xx JSON response.
  ///
  /// A 503 `ESTATE_BUNDLE_*` body that does not decode as `BundleErrorBody` falls through to row 10, so the reason
  /// is still carried. `NOT_READY` on a status other than 503 is row 10.
  static func classifyErrorBody(status: Int, body: Data, contentType: String?,
                                retryAfter: String?, now: Date) -> PulseError {
    let decoder = JSONDecoder()
    guard let probe = try? decoder.decode(ErrorCodeProbe.self, from: body) else {
      return .nonPulse(.notJSON(contentType: contentType))                                          // 10a
    }
    if status == 503 && probe.code == APIErrorCode.notReady.rawValue { return .notReady }           // 8
    if status == 503 && probe.code.hasPrefix(bundleErrorCodePrefix),
       let bundle = try? decoder.decode(BundleErrorBody.self, from: body) {
      return .bundle(kind: bundle.kind, message: bundle.message)                                    // 9
    }
    guard let envelope = try? decoder.decode(ErrorEnvelope.self, from: body) else {
      return .nonPulse(.notJSON(contentType: contentType))                                          // 10a
    }
    return .server(status: status, code: envelope.code, message: envelope.message,
                   retryAfter: parseRetryAfter(retryAfter, now: now),
                   reason: refusalReason(envelope))                                                 // 10
  }

  /// The envelope's `details.reason` when it is a string that wholly matches `^[a-z][a-z0-9-]{0,63}$`, else `nil`.
  /// Rows 6 and 10 carry it on `.server`; any other shape (number, bool, ill-formed text) is dropped.
  static func refusalReason(_ envelope: ErrorEnvelope) -> String? {
    guard case .string(let value)? = envelope.details?["reason"],
          value.wholeMatch(of: refusalReasonPattern) != nil else { return nil }
    return value
  }

  /// The grammar of a refusal reason token.
  static var refusalReasonPattern: Regex<Substring> { #/[a-z][a-z0-9-]{0,63}/# }

  /// Reads only `code`, to route between `BundleErrorBody` and `ErrorEnvelope`.
  struct ErrorCodeProbe: Decodable { let code: String }
}

// MARK: - Retry-After

extension Classifier {
  /// HTTP-date forms: IMF-fixdate, then the obsolete RFC 850 and asctime forms.
  static let httpDateFormats = [
    "EEE, dd MMM yyyy HH:mm:ss 'GMT'",
    "EEEE, dd-MMM-yy HH:mm:ss 'GMT'",
    "EEE MMM d HH:mm:ss yyyy",
  ]

  /// Parses a `Retry-After` value.
  ///
  /// - delta-seconds (`^[0-9]+$`): that many seconds. A value that overflows `Int64` → `nil`.
  /// - HTTP-date: the time from `now` to the date, rounded up to the millisecond; a past date → `.zero`.
  /// - absent, empty or anything else → `nil`.
  ///
  /// The client never waits on it; it only reports it.
  static func parseRetryAfter(_ raw: String?, now: Date) -> Duration? {
    guard let value = raw?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
    if value.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }) {
      return Int64(value).map { .seconds($0) }
    }
    // asctime pads single-digit days with a second space; collapse runs of spaces first.
    let collapsed = value.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    for format in httpDateFormats {
      let f = DateFormatter()                 // built per call: rare path, and DateFormatter is not Sendable
      f.locale = Locale(identifier: "en_US_POSIX")
      f.timeZone = TimeZone(identifier: "GMT")
      f.dateFormat = format
      if let date = f.date(from: collapsed) {
        let delta = date.timeIntervalSince(now)
        guard delta > 0 else { return .zero }
        return .milliseconds(Int64((delta * 1000).rounded(.up)))
      }
    }
    return nil
  }
}

// MARK: - Session shape (row S)

extension Classifier {
  /// `true` when `body` is a JSON object with a non-null `authMode` member. Any other JSON (or invalid JSON) → false.
  ///
  /// Checked before decoding a session, so a JSON page from another service is "not Pulse", never "server too old".
  static func hasPulseSessionShape(_ body: Data) -> Bool {
    (try? JSONDecoder().decode(SessionShapeProbe.self, from: body))?.hasAuthMode ?? false
  }

  /// Probes for `authMode` without decoding anything else.
  struct SessionShapeProbe: Decodable {
    let hasAuthMode: Bool
    init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: AnyCodingKey.self)   // throws for a non-object
      let key = AnyCodingKey("authMode")
      hasAuthMode = container.contains(key) && !((try? container.decodeNil(forKey: key)) ?? true)
    }
  }

  /// A string coding key for probes.
  struct AnyCodingKey: CodingKey {
    let stringValue: String
    let intValue: Int? = nil
    init(_ string: String) { stringValue = string }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
  }
}

// MARK: - Decoding (row 11)

extension Classifier {
  /// Decodes a 2xx body. Any failure is `.decoding` with value-free diagnostics.
  static func decode<Value: Decodable>(_: Value.Type, from body: Data, operation: ContractOperation,
                                       decoder: JSONDecoder) throws(PulseError) -> Value {
    do {
      return try decoder.decode(Value.self, from: body)
    } catch let error as DecodingError {
      throw .decoding(diagnostics(for: error, operation: operation))
    } catch {
      throw .decoding(DecodingDiagnostics(operation: operation, codingPath: "", kind: "dataCorrupted"))
    }
  }

  /// Builds diagnostics from a `DecodingError`: the coding path and the error kind with the expected **type name**.
  /// The error context's free text and nested error are never read, because they may quote input.
  static func diagnostics(for error: DecodingError, operation: ContractOperation) -> DecodingDiagnostics {
    let kind: String
    let path: [any CodingKey]
    switch error {
    case .typeMismatch(let type, let context):
      kind = "typeMismatch(\(type))"; path = context.codingPath
    case .valueNotFound(let type, let context):
      kind = "valueNotFound(\(type))"; path = context.codingPath
    case .keyNotFound(let key, let context):
      kind = "keyNotFound"; path = context.codingPath + [key]
    case .dataCorrupted(let context):
      kind = "dataCorrupted"; path = context.codingPath
    @unknown default:
      kind = "dataCorrupted"; path = []
    }
    return DecodingDiagnostics(operation: operation, codingPath: renderPath(path), kind: kind)
  }

  /// Properties whose JSON value is a string-keyed map: their keys are data (label names, host names), not schema.
  static let mapValuedProperties: Set<String> = [
    "annotations", "labels", "identities", "details", "options", "responseMapping",
  ]

  /// Renders `hosts[3].services[0].status`. A key directly below a map-valued property is rendered `{key}`, so no
  /// data value (a label name, a host) reaches the diagnostics.
  static func renderPath(_ path: [any CodingKey]) -> String {
    var out = ""
    var parentIsMap = false
    for key in path {
      if parentIsMap {
        out += ".{key}"
        parentIsMap = false
      } else if let index = key.intValue {
        out += "[\(index)]"
      } else {
        out += out.isEmpty ? key.stringValue : "." + key.stringValue
        parentIsMap = mapValuedProperties.contains(key.stringValue)
      }
    }
    return out
  }
}

extension DecodingDiagnostics {
  /// Value-free diagnostics from any decoding failure. A `DecodingError` goes through
  /// `Classifier.diagnostics(for:operation:)`; any other error is `dataCorrupted` with an empty path, as in
  /// `Classifier.decode`. Used by `EventStream` for an undecodable `tick`.
  init(operation: ContractOperation, error: any Error) {
    if let decodingError = error as? DecodingError {
      self = Classifier.diagnostics(for: decodingError, operation: operation)
    } else {
      self.init(operation: operation, codingPath: "", kind: "dataCorrupted")
    }
  }
}
