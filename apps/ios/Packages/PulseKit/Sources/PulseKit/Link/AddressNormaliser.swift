import Foundation

/// Why `AddressNormaliser.normaliseBase` refused an input. Mirrors `ConnectLinkRefusal` in
/// `packages/web-data/src/contract/connect-link.ts`, minus `too-long` (readers apply no length limit).
public enum BaseRefusal: String, Error, Sendable, Hashable {
  case unparseable, credentials, notHTTPS, loopback
}

/// Normalises and vets server base addresses by the contract's rules (CONTRACT.md "Connect link").
///
/// A caseless namespace. Both entry points are pure and total: they never throw, never trap, read no global state and
/// perform no I/O, DNS lookup or network request. They behave identically in Debug and Release builds.
/// `normaliseBase` mirrors `normaliseBaseUrl` in `packages/web-data/src/contract/connect-link.ts`.
public enum AddressNormaliser {}

// MARK: - Shared helpers

/// A run of input code points.
typealias Scalars = ArraySlice<Unicode.Scalar>

extension Unicode.Scalar {
  /// `A-Z` or `a-z`.
  var isASCIIAlpha: Bool { (0x41...0x5A).contains(value) || (0x61...0x7A).contains(value) }
  /// `0-9`.
  var isASCIIDigit: Bool { (0x30...0x39).contains(value) }
  /// Alpha or digit.
  var isASCIIAlphanumeric: Bool { isASCIIAlpha || isASCIIDigit }
  /// The value of an ASCII hex digit, or nil.
  var hexValue: UInt32? {
    switch value {
    case 0x30...0x39: value - 0x30
    case 0x41...0x46: value - 0x41 + 10
    case 0x61...0x66: value - 0x61 + 10
    default: nil
    }
  }
}

/// ASCII-only lower-casing (WHATWG "ASCII lowercase"); non-ASCII scalars are unchanged.
func asciiLowercased<S: Sequence>(_ scalars: S) -> String where S.Element == Unicode.Scalar {
  var view = String.UnicodeScalarView()
  for s in scalars { view.append(s.isASCIIAlpha && s.value < 0x61 ? Unicode.Scalar(s.value + 0x20)! : s) }
  return String(view)
}

enum URLInput {
  /// WHATWG basic URL parser, preprocessing: strip leading and trailing C0 control or space (U+0000–U+0020), then
  /// remove every ASCII tab or newline (U+0009, U+000A, U+000D) anywhere.
  static func preprocess(_ input: String) -> Scalars {
    let all = Array(input.unicodeScalars)
    var lo = all.startIndex, hi = all.endIndex
    while lo < hi, all[lo].value <= 0x20 { lo += 1 }
    while hi > lo, all[hi - 1].value <= 0x20 { hi -= 1 }
    return ArraySlice(all[lo..<hi].filter { $0 != "\t" && $0 != "\n" && $0 != "\r" })
  }

  /// WHATWG scheme start + scheme state with no base URL: an ASCII alpha, then ASCII alphanumerics, `+`, `-`, `.`,
  /// then `:`. Returns the ASCII-lower-cased scheme and the code points after the colon, or nil when there is no
  /// scheme (WHATWG: "no scheme state" with a null base is a failure).
  static func splitScheme(_ s: Scalars) -> (scheme: String, rest: Scalars)? {
    guard let first = s.first, first.isASCIIAlpha else { return nil }
    var i = s.startIndex
    while i < s.endIndex {
      let c = s[i]
      if c == ":" { return (asciiLowercased(s[s.startIndex..<i]), s[(i + 1)...]) }
      guard c.isASCIIAlphanumeric || c == "+" || c == "-" || c == "." else { return nil }
      i += 1
    }
    return nil
  }
}

/// The authority component split as WHATWG's authority and host states do.
struct Authority: Sendable {
  /// True when the username or the password would be non-empty.
  let hasCredentials: Bool
  /// The raw host text (before host parsing).
  let host: Scalars
  /// The raw port text after the first `:` outside brackets; nil when there is no such `:`.
  let port: Scalars?

  /// Splits `user:pass@host:port`. Returns nil where WHATWG fails:
  /// - an `@` with nothing after it;
  /// - a `:` port delimiter with an empty host before it.
  ///
  /// Userinfo is everything before the last `@`. The username is the userinfo before its first `:`, the password the
  /// rest. Both are empty exactly when the userinfo is `""` or `":"`.
  static func split(_ a: Scalars) -> Authority? {
    var hostPort = a
    var credentials = false
    if let at = a.lastIndex(of: "@") {
      let userinfo = a[a.startIndex..<at]
      credentials = !(userinfo.isEmpty || (userinfo.count == 1 && userinfo.first == ":"))
      hostPort = a[(at + 1)...]
      if hostPort.isEmpty { return nil }
    }
    var insideBrackets = false
    for j in hostPort.indices {
      switch hostPort[j] {
      case "[": insideBrackets = true
      case "]": insideBrackets = false
      case ":" where !insideBrackets:
        let host = hostPort[hostPort.startIndex..<j]
        if host.isEmpty { return nil }
        return Authority(hasCredentials: credentials, host: host, port: hostPort[(j + 1)...])
      default: break
      }
    }
    return Authority(hasCredentials: credentials, host: hostPort, port: nil)
  }
}

/// Result of WHATWG port parsing.
enum PortParse: Sendable, Equatable {
  /// No port, or an empty port.
  case absent
  /// A port number, leading zeros allowed (`0443` is 443).
  case value(UInt16)
  /// A non-digit, or a value above 65535: URL failure.
  case invalid

  static func parse(_ p: Scalars?) -> PortParse {
    guard let p, !p.isEmpty else { return .absent }
    var v = 0
    for c in p {
      guard c.isASCIIDigit else { return .invalid }
      v = v * 10 + Int(c.value - 0x30)
      if v > 65_535 { return .invalid }
    }
    return .value(UInt16(v))
  }
}

enum PercentEncoding {
  /// WHATWG "path percent-encode set": C0 controls, code points above U+007E, space, `"`, `#`, `<`, `>`, `?`, `` ` ``,
  /// `{`, `}`.
  static func inPathSet(_ c: Unicode.Scalar) -> Bool {
    c.value < 0x20 || c.value > 0x7E || " \"#<>?`{}".unicodeScalars.contains(c)
  }

  /// Appends `c`, UTF-8 percent-encoded with upper-case hex when it is in the path set.
  static func appendPathEncoded(_ c: Unicode.Scalar, to buffer: inout String) {
    guard inPathSet(c) else { buffer.unicodeScalars.append(c); return }
    UTF8.encode(c) { byte in buffer += "%" + hex2(byte) }
  }

  /// WHATWG "percent-decode" over the UTF-8 encoding of `s`: `%` + two hex digits becomes that byte; anything else,
  /// including a `%` not followed by two hex digits, is kept as its UTF-8 bytes. `plusAsSpace` additionally maps `+`
  /// to 0x20 (form-urlencoded parsing only).
  static func percentDecode(_ s: Scalars, plusAsSpace: Bool = false) -> [UInt8] {
    var bytes: [UInt8] = []
    var i = s.startIndex
    while i < s.endIndex {
      let c = s[i]
      if plusAsSpace, c == "+" {
        bytes.append(0x20); i += 1
      } else if c == "%", i + 2 < s.endIndex, let h = s[i + 1].hexValue, let l = s[i + 2].hexValue {
        bytes.append(UInt8(h * 16 + l)); i += 3
      } else {
        UTF8.encode(c) { bytes.append($0) }; i += 1
      }
    }
    return bytes
  }

  /// Two upper-case hex digits.
  static func hex2(_ byte: UInt8) -> String {
    let digits = Array("0123456789ABCDEF")
    return String([digits[Int(byte >> 4)], digits[Int(byte & 0x0F)]])
  }
}

// MARK: - WHATWG subset parser

/// The parts of a WHATWG-parsed URL that `normaliseBase` reads.
struct ParsedURL: Sendable, Equatable {
  /// ASCII lower-case scheme, without the colon.
  let scheme: String
  /// `url.username !== "" || url.password !== ""` in the reference.
  let hasCredentials: Bool
  /// The canonical host; nil when the URL has no authority.
  let host: CanonicalHost?
  /// The port; nil when absent, empty, or the scheme's default.
  let port: UInt16?
  /// The WHATWG path list, computed for the `https` scheme only (empty otherwise).
  let pathSegments: [String]
  /// WHATWG `pathname` for a special URL: "/" + segments joined by "/".
  var serialisedPath: String { "/" + pathSegments.joined(separator: "/") }
}

enum BaseURLParser {
  static let specialNonFile: Set<String> = ["ftp", "http", "https", "ws", "wss"]

  /// The default port of a special scheme.
  static func defaultPort(_ scheme: String) -> UInt16? {
    switch scheme {
    case "http", "ws": 80
    case "https", "wss": 443
    case "ftp": 21
    default: nil
    }
  }

  /// `new URL(input)` succeeding (non-nil) or throwing (nil), reduced to `ParsedURL`.
  static func parse(_ input: String) -> ParsedURL? {
    guard let split = URLInput.splitScheme(URLInput.preprocess(input)) else { return nil }
    if split.scheme == "file" { return parseFile(split.rest) }
    if specialNonFile.contains(split.scheme) { return parseSpecial(scheme: split.scheme, split.rest) }
    return parseNonSpecial(scheme: split.scheme, split.rest)
  }

  static func parseSpecial(scheme: String, _ rest: Scalars) -> ParsedURL? {
    var i = rest.startIndex
    // Special schemes skip any number of leading slashes and backslashes.
    while i < rest.endIndex, rest[i] == "/" || rest[i] == "\\" { i += 1 }
    let authorityEnd = rest[i...].firstIndex { $0 == "/" || $0 == "\\" || $0 == "?" || $0 == "#" } ?? rest.endIndex
    guard let authority = Authority.split(rest[i..<authorityEnd]),
          let host = HostCanonicaliser.parseSpecialHost(authority.host)   // an empty host is a failure
    else { return nil }
    let port: UInt16?
    switch PortParse.parse(authority.port) {
    case .invalid: return nil
    case .absent: port = nil
    case .value(let v): port = (v == defaultPort(scheme)) ? nil : v
    }
    var segments: [String] = []
    if scheme == "https" {
      let afterAuthority = rest[authorityEnd...]
      let pathEnd = afterAuthority.firstIndex { $0 == "?" || $0 == "#" } ?? afterAuthority.endIndex
      segments = PathNormaliser.segments(afterAuthority[afterAuthority.startIndex..<pathEnd], special: true)
    }
    return ParsedURL(scheme: scheme, hasCredentials: authority.hasCredentials, host: host, port: port,
                     pathSegments: segments)
  }

  static func parseFile(_ rest: Scalars) -> ParsedURL? {
    let isSlash: (Unicode.Scalar) -> Bool = { $0 == "/" || $0 == "\\" }
    guard rest.count >= 2, isSlash(rest[rest.startIndex]), isSlash(rest[rest.startIndex + 1]) else {
      return ParsedURL(scheme: "file", hasCredentials: false, host: nil, port: nil, pathSegments: [])
    }
    let start = rest.startIndex + 2
    let end = rest[start...].firstIndex { isSlash($0) || $0 == "?" || $0 == "#" } ?? rest.endIndex
    let hostText = rest[start..<end]
    let isDriveLetter = hostText.count == 2 && hostText.first!.isASCIIAlpha
      && (hostText.last == ":" || hostText.last == "|")
    if hostText.isEmpty || isDriveLetter {
      return ParsedURL(scheme: "file", hasCredentials: false, host: .empty, port: nil, pathSegments: [])
    }
    guard let host = HostCanonicaliser.parseSpecialHost(hostText) else { return nil }
    return ParsedURL(scheme: "file", hasCredentials: false, host: host, port: nil, pathSegments: [])
  }

  static func parseNonSpecial(scheme: String, _ rest: Scalars) -> ParsedURL? {
    guard rest.count >= 2, rest[rest.startIndex] == "/", rest[rest.startIndex + 1] == "/" else {
      // Opaque path (`mailto:x`, `pulse.example.com:8443`): parses, no credentials.
      return ParsedURL(scheme: scheme, hasCredentials: false, host: nil, port: nil, pathSegments: [])
    }
    let start = rest.startIndex + 2
    let end = rest[start...].firstIndex { $0 == "/" || $0 == "?" || $0 == "#" } ?? rest.endIndex
    guard let authority = Authority.split(rest[start..<end]),
          let host = HostCanonicaliser.parseOpaqueHost(authority.host)
    else { return nil }
    if case .invalid = PortParse.parse(authority.port) { return nil }
    return ParsedURL(scheme: scheme, hasCredentials: authority.hasCredentials, host: host, port: nil,
                     pathSegments: [])
  }
}

/// WHATWG path start state + path state, no base.
enum PathNormaliser {
  /// The WHATWG path list for `path` (the text between the authority and `?`/`#`).
  /// - special: `\` is also a separator, and an empty path becomes `[""]` (pathname "/").
  /// - non-special: an empty path stays `[]` (pathname "").
  /// Each code point is appended percent-encoded with the path percent-encode set. Existing `%xx` escapes are kept
  /// as written (case included); `normaliseBase` upper-cases them afterwards, as the reference does.
  static func segments(_ path: Scalars, special: Bool) -> [String] {
    let isSeparator: (Unicode.Scalar) -> Bool = special ? { $0 == "/" || $0 == "\\" } : { $0 == "/" }
    var rest = path
    if let f = rest.first, isSeparator(f) { rest = rest.dropFirst() } else if !special && rest.isEmpty { return [] }
    var out: [String] = []
    var buffer = ""
    var i = rest.startIndex
    while true {
      let atEnd = i == rest.endIndex
      if atEnd || isSeparator(rest[i]) {
        if isDoubleDot(buffer) {
          if !out.isEmpty { out.removeLast() }
          if atEnd { out.append("") }
        } else if isSingleDot(buffer) {
          if atEnd { out.append("") }
        } else {
          out.append(buffer)
        }
        buffer = ""
        if atEnd { break }
      } else {
        PercentEncoding.appendPathEncoded(rest[i], to: &buffer)
      }
      i += 1
    }
    return out
  }

  /// `.` or `%2e` (ASCII case-insensitive).
  static func isSingleDot(_ s: String) -> Bool { s == "." || s.lowercased() == "%2e" }
  /// `..`, `.%2e`, `%2e.`, `%2e%2e` (ASCII case-insensitive).
  static func isDoubleDot(_ s: String) -> Bool {
    ["..", ".%2e", "%2e.", "%2e%2e"].contains(s.lowercased())
  }
}

// MARK: - Checks and output

extension AddressNormaliser {
  /// Normalise and vet a base URL. Checks run in this order and the first failure is returned:
  /// 1. the input parses as a WHATWG URL, else `.unparseable`;
  /// 2. it has no username and no password, else `.credentials` (before the scheme check, so a plain-HTTP address
  ///    with a username is `.credentials`);
  /// 3. its scheme is `https`, else `.notHTTPS`;
  /// 4. its host is not loopback or unspecified, else `.loopback`.
  ///
  /// On success the result is `https://<host>[:<port>]<path>`: host lower-cased and canonical, default port dropped,
  /// repeated slashes collapsed, `%xx` escapes upper-cased, no trailing slash, no query, no fragment. Normalising
  /// `result.absoluteString` again returns an equal URL (idempotent). The result's `absoluteString` is the server's
  /// identity.
  ///
  /// - Parameter input: Untrusted text: a `url` link parameter, or manual entry after `normaliseManualEntry` has
  ///   added a scheme. Any length is accepted.
  /// - Returns: The normalised `https` base URL, or the first failing check.
  public static func normaliseBase(_ input: String) -> Result<URL, BaseRefusal> {
    guard let parsed = BaseURLParser.parse(input) else { return .failure(.unparseable) }
    if parsed.hasCredentials { return .failure(.credentials) }
    guard parsed.scheme == "https", let host = parsed.host else { return .failure(.notHTTPS) }
    if host.isLoopback { return .failure(.loopback) }
    let path = trimTrailingSlash(upperCaseEscapes(collapseSlashes(parsed.serialisedPath)))
    let port = parsed.port.map { ":\($0)" } ?? ""
    let string = "https://" + host.serialised + port + path
    // Refuse what RFC 3986 cannot hold verbatim rather than let Foundation re-encode it.
    guard RFC3986.isRepresentable(host: host, path: path),
          let url = URL(string: string, encodingInvalidCharacters: false),
          url.absoluteString == string
    else { return .failure(.unparseable) }
    return .success(url)
  }

  /// Classify and normalise what the operator typed in manual entry:
  /// 1. trim surrounding whitespace and newlines;
  /// 2. text starting with `pulse:` (ASCII case-insensitive) is a connect link: `ConnectLink.parse`;
  /// 3. otherwise prepend `https://` only when no scheme is present (`^[A-Za-z][A-Za-z0-9+.-]*://`);
  /// 4. `normaliseBase`.
  ///
  /// - Parameter input: Raw text from the manual-entry field.
  /// - Returns: `.link` / `.rejected` for a connect link; `.base` / `.refused` for a bare address.
  public static func normaliseManualEntry(_ input: String) -> ManualEntryResult {
    let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
    if asciiLowercased(trimmed.unicodeScalars.prefix(6)) == "pulse:" {
      switch ConnectLink.parse(trimmed) {
      case .success(let link): return .link(link)
      case .failure(let rejection): return .rejected(rejection)
      }
    }
    let candidate = hasExplicitScheme(trimmed) ? trimmed : "https://" + trimmed
    switch normaliseBase(candidate) {
    case .success(let url): return .base(url)
    case .failure(let refusal): return .refused(refusal)
    }
  }

  /// `^[A-Za-z][A-Za-z0-9+.-]*://`. The character class excludes ":", so a greedy scan to the first non-class
  /// character is equivalent to the regex. `URLComponents.scheme` is not used: it reads `pulse.example.com:8443` as
  /// having the scheme `pulse.example.com`.
  static func hasExplicitScheme(_ s: String) -> Bool {
    let u = Array(s.unicodeScalars)
    guard let first = u.first, first.isASCIIAlpha else { return false }
    var i = 1
    while i < u.count, u[i].isASCIIAlphanumeric || u[i] == "+" || u[i] == "-" || u[i] == "." { i += 1 }
    return i + 2 < u.count && u[i] == ":" && u[i + 1] == "/" && u[i + 2] == "/"
  }

  /// `path.replace(/\/{2,}/g, "/")`.
  static func collapseSlashes(_ path: String) -> String {
    var out = String.UnicodeScalarView()
    for c in path.unicodeScalars where !(c == "/" && out.last == "/") { out.append(c) }
    return String(out)
  }

  /// `path.replace(/%[0-9a-fA-F]{2}/g, e => e.toUpperCase())`.
  static func upperCaseEscapes(_ path: String) -> String {
    var s = Array(path.unicodeScalars)
    var i = 0
    while i < s.count {
      if s[i] == "%", i + 2 < s.count, s[i + 1].hexValue != nil, s[i + 2].hexValue != nil {
        s[i + 1] = upperHex(s[i + 1])
        s[i + 2] = upperHex(s[i + 2])
        i += 3
      } else { i += 1 }
    }
    return String(String.UnicodeScalarView(s))
  }

  /// An ASCII hex digit in upper case (`a-f` → `A-F`; others unchanged).
  static func upperHex(_ c: Unicode.Scalar) -> Unicode.Scalar {
    (0x61...0x66).contains(c.value) ? Unicode.Scalar(UInt8(c.value - 0x20)) : c
  }

  /// Removes one trailing slash (after collapsing there is at most one).
  static func trimTrailingSlash(_ path: String) -> String {
    path.hasSuffix("/") ? String(path.dropLast()) : path
  }
}

enum RFC3986 {
  /// unreserved / sub-delims.
  static func isRegNameScalar(_ c: Unicode.Scalar) -> Bool {
    c.isASCIIAlphanumeric || "-._~!$&'()*+,;=".unicodeScalars.contains(c)
  }

  /// True when `URL(string:encodingInvalidCharacters: false)` can hold the normalised string unchanged:
  /// - a domain host contains only unreserved and sub-delim characters (IPv4 and bracketed IPv6 always qualify);
  /// - the path contains only `pchar` and `/`, with every `%` followed by two hex digits.
  /// WHATWG leaves `[`, `]`, `^`, `|` and a bare `%` raw in paths, and allows `"`, `` ` ``, `{`, `}` in domains;
  /// those inputs are refused.
  static func isRepresentable(host: CanonicalHost, path: String) -> Bool {
    if case .domain(let d) = host, !d.unicodeScalars.allSatisfy(isRegNameScalar) { return false }
    let p = Array(path.unicodeScalars)
    var i = 0
    while i < p.count {
      let c = p[i]
      if c == "%" {
        guard i + 2 < p.count, p[i + 1].hexValue != nil, p[i + 2].hexValue != nil else { return false }
        i += 3; continue
      }
      guard isRegNameScalar(c) || c == ":" || c == "@" || c == "/" else { return false }
      i += 1
    }
    return true
  }
}
