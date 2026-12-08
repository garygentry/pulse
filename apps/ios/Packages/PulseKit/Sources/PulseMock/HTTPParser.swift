import Foundation

/// HTTP/1.1 request parser. A body is read when `Content-Length` declares one (up to `maxBodyBytes`); chunked
/// `Transfer-Encoding` is refused.
///
/// Incremental: bytes are appended as they arrive and `next()` yields complete requests in order (pipelining is
/// served strictly in order by the caller). The head ends at the first blank line; a bare `\n\n` is accepted as well as
/// `\r\n\r\n`, for hand-typed `nc` sessions.
struct HTTPParser: Sendable {
  private let maxHeaderBytes: Int
  private let maxBodyBytes: Int
  private var buffer: [UInt8] = []

  init(maxHeaderBytes: Int, maxBodyBytes: Int = 8_192) {
    self.maxHeaderBytes = maxHeaderBytes
    self.maxBodyBytes = maxBodyBytes
  }

  /// Appends bytes received from the connection.
  mutating func append(_ data: Data) {
    buffer.append(contentsOf: data)
  }

  /// The next complete request (head and body), or `nil` if more bytes are needed.
  /// - Throws: `HTTPParseError`; the connection answers with `400` / `413` / `431` and closes.
  mutating func next() throws(HTTPParseError) -> HTTPRequest? {
    // Leading empty lines before a request line are ignored (RFC 9112 §2.2).
    let leading = buffer.prefix(while: { $0 == Self.cr || $0 == Self.lf }).count
    if leading > 0 { buffer.removeFirst(leading) }
    guard !buffer.isEmpty else { return nil }

    guard let end = Self.headEnd(in: buffer) else {
      if buffer.count > maxHeaderBytes { throw .headerTooLarge }
      return nil
    }
    guard end <= maxHeaderBytes else { throw .headerTooLarge }
    let (request, length) = try Self.parseHead(Array(buffer[..<end]))
    guard length <= maxBodyBytes else { throw .bodyTooLarge }
    guard buffer.count >= end + length else { return nil }
    let body = Data(buffer[end..<(end + length)])
    buffer.removeFirst(end + length)
    return HTTPRequest(
      method: request.method, target: request.target, version: request.version, headers: request.headers, body: body)
  }

  private static let cr: UInt8 = 0x0D
  private static let lf: UInt8 = 0x0A

  /// The index just past the blank line that ends the head, or `nil`.
  private static func headEnd(in bytes: [UInt8]) -> Int? {
    var i = 1
    while i < bytes.count {
      if bytes[i] == lf {
        if bytes[i - 1] == lf { return i + 1 }
        if bytes[i - 1] == cr, i >= 2, bytes[i - 2] == lf { return i + 1 }
      }
      i += 1
    }
    return nil
  }

  /// The request without its body, and the declared body length.
  private static func parseHead(_ head: [UInt8]) throws(HTTPParseError) -> (HTTPRequest, Int) {
    // Decoding with replacement never fails; a non-UTF-8 byte cannot form a valid token, so it is refused below.
    let text = String(decoding: head, as: UTF8.self)
    // "\r\n" is a single Character, so split on either form of line break.
    var lines = text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" })
      .map { line -> Substring in
      line.hasSuffix("\r") ? line.dropLast() : line
    }
    while let last = lines.last, last.isEmpty { lines.removeLast() }
    guard let requestLine = lines.first else { throw .malformedRequestLine }

    let parts = requestLine.split(separator: " ", omittingEmptySubsequences: false)
    guard parts.count == 3, !parts[0].isEmpty, !parts[1].isEmpty,
          parts[0].allSatisfy(isTokenCharacter), parts[1].hasPrefix("/"),
          !parts[1].contains(where: { $0.isWhitespace })
    else { throw .malformedRequestLine }
    guard parts[2].hasPrefix("HTTP/") else { throw .malformedRequestLine }
    let version: HTTPVersion
    switch parts[2] {
    case "HTTP/1.1": version = .http11
    case "HTTP/1.0": version = .http10
    default: throw .unsupportedVersion
    }

    var fields: [HTTPHeaders.Field] = []
    for line in lines.dropFirst() {
      guard let colon = line.firstIndex(of: ":") else { throw .malformedHeader }
      let name = line[..<colon]
      guard !name.isEmpty, name.allSatisfy(isTokenCharacter) else { throw .malformedHeader }
      let value = line[line.index(after: colon)...].trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
      fields.append(.init(name: String(name), value: value))
    }
    let headers = HTTPHeaders(fields.map { (name: $0.name, value: $0.value) })

    if !headers.values("transfer-encoding").isEmpty { throw .bodyNotSupported }
    var length: Int?
    for value in headers.values("content-length") {
      guard !value.isEmpty, value.allSatisfy(\.isASCII), let parsed = Int(value), parsed >= 0 else {
        throw .malformedHeader
      }
      if let length, length != parsed { throw .malformedHeader }
      length = parsed
    }
    let request = HTTPRequest(
      method: String(parts[0]), target: String(parts[1]), version: version, headers: headers, body: Data())
    return (request, length ?? 0)
  }

  /// RFC 9110 `tchar`.
  private static func isTokenCharacter(_ c: Character) -> Bool {
    guard c.isASCII, let ascii = c.asciiValue else { return false }
    if c.isLetter || c.isNumber { return true }
    return "!#$%&'*+-.^_`|~".utf8.contains(ascii)
  }
}

/// One parsed request head.
struct HTTPRequest: Sendable, Equatable {
  /// Case-sensitive token, e.g. `GET`.
  let method: String
  /// Origin-form, percent-encoded.
  let target: String
  let version: HTTPVersion
  let headers: HTTPHeaders
  /// Exactly `Content-Length` bytes; empty when none was declared (every GET).
  let body: Data

  init(method: String, target: String, version: HTTPVersion, headers: HTTPHeaders, body: Data = Data()) {
    self.method = method
    self.target = target
    self.version = version
    self.headers = headers
    self.body = body
  }

  /// `target` before `?`, still encoded.
  var rawPath: Substring {
    if let q = target.firstIndex(of: "?") { target[..<q] } else { target[...] }
  }

  /// `target` after `?`, or `nil`.
  var rawQuery: Substring? {
    guard let q = target.firstIndex(of: "?") else { return nil }
    return target[target.index(after: q)...]
  }

  /// HTTP/1.1: true unless `Connection: close`. HTTP/1.0: true only with `Connection: keep-alive`.
  var keepAlive: Bool {
    let tokens = headers.values("connection")
      .flatMap { $0.split(separator: ",") }
      .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
    switch version {
    case .http11: return !tokens.contains("close")
    case .http10: return tokens.contains("keep-alive")
    }
  }
}

enum HTTPVersion: Sendable, Equatable { case http10, http11 }

/// Case-insensitive header lookup; insertion order kept.
struct HTTPHeaders: Sendable, Equatable {
  struct Field: Sendable, Equatable {
    let name: String
    let value: String
  }

  let fields: [Field]

  init(_ fields: [(name: String, value: String)]) {
    self.fields = fields.map { Field(name: $0.name, value: $0.value) }
  }

  /// The first value for `name`, compared case-insensitively.
  subscript(_ name: String) -> String? { values(name).first }

  /// Every value for `name`, in order.
  func values(_ name: String) -> [String] {
    let wanted = name.lowercased()
    return fields.filter { $0.name.lowercased() == wanted }.map(\.value)
  }

  /// Lower-cased name → first value, for `MockRequestRecord`.
  var lowercasedFirstValues: [String: String] {
    var result: [String: String] = [:]
    for field in fields where result[field.name.lowercased()] == nil {
      result[field.name.lowercased()] = field.value
    }
    return result
  }
}

enum HTTPParseError: Error, Sendable, Equatable {
  /// Not `<method> SP <target> SP HTTP/1.x`.
  case malformedRequestLine
  /// Anything but HTTP/1.0 or HTTP/1.1.
  case unsupportedVersion
  /// No colon, or whitespace before the colon.
  case malformedHeader
  /// The head exceeds `maxHeaderBytes` without a blank line.
  case headerTooLarge
  /// Any `Transfer-Encoding` (only `Content-Length` bodies are read).
  case bodyNotSupported
  /// `Content-Length` larger than `maxBodyBytes`.
  case bodyTooLarge

  /// The status the connection answers with before closing.
  var status: Int {
    switch self {
    case .headerTooLarge: 431
    case .bodyTooLarge: 413
    default: 400
    }
  }
}

/// A complete non-stream response.
struct HTTPResponse: Sendable, Equatable {
  var status: Int
  /// Order preserved; written as given.
  var headers: [(String, String)]
  /// Empty for 304.
  var body: Data

  /// The first value of a header, compared case-insensitively.
  func header(_ name: String) -> String? {
    headers.first { $0.0.lowercased() == name.lowercased() }?.1
  }

  /// Status line + headers + `Content-Length` (omitted for 204 and 304) + `Connection` + CRLF + body.
  func serialized(keepAlive: Bool) -> Data {
    var head = "HTTP/1.1 \(status) \(reasonPhrase(status))\r\n"
    for (name, value) in headers { head += "\(name): \(value)\r\n" }
    if status != 304, status != 204 { head += "Content-Length: \(body.count)\r\n" }
    head += "Connection: \(keepAlive ? "keep-alive" : "close")\r\n\r\n"
    var data = Data(head.utf8)
    data.append(body)
    return data
  }

  static func == (lhs: HTTPResponse, rhs: HTTPResponse) -> Bool {
    lhs.status == rhs.status && lhs.body == rhs.body
      && lhs.headers.map(\.0) == rhs.headers.map(\.0) && lhs.headers.map(\.1) == rhs.headers.map(\.1)
  }
}

/// Reason phrases for every status the mock sends.
func reasonPhrase(_ status: Int) -> String {
  switch status {
  case 200: "OK"
  case 201: "Created"
  case 204: "No Content"
  case 304: "Not Modified"
  case 400: "Bad Request"
  case 401: "Unauthorized"
  case 403: "Forbidden"
  case 404: "Not Found"
  case 405: "Method Not Allowed"
  case 409: "Conflict"
  case 413: "Content Too Large"
  case 429: "Too Many Requests"
  case 431: "Request Header Fields Too Large"
  case 500: "Internal Server Error"
  case 503: "Service Unavailable"
  default: "Unknown"
  }
}
