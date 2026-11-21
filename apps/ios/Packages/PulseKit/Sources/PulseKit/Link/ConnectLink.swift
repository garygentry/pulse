import Foundation

/// A validated connect link (CONTRACT.md "Connect link").
public struct ConnectLink: Sendable, Hashable {
  /// The normalised base URL.
  public let baseURL: URL
  /// Every parameter except `v` and `url`, first occurrence winning. Unknown parameters are kept and ignored here.
  /// May contain secrets (`pair`); never log or display this dictionary.
  public let extras: [String: String]
}

/// The contract's `ConnectLinkRejection`.
public enum LinkRejection: Error, Sendable, Hashable, CaseIterable {
  case wrongScheme, unsupportedVersion, missingURL, malformedURL, notHTTPS
}

/// Result of `AddressNormaliser.normaliseManualEntry`.
public enum ManualEntryResult: Sendable, Hashable {
  /// A bare address, normalised.
  case base(URL)
  /// The input was a connect link and it validated.
  case link(ConnectLink)
  /// A bare address was refused.
  case refused(BaseRefusal)
  /// A connect link was rejected.
  case rejected(LinkRejection)
}

/// Connect-link constants, replicating `packages/web-data/src/contract/connect-link.ts`.
enum ConnectLinkConstants {
  /// `CONNECT_LINK_SCHEME` without the colon.
  static let scheme = "pulse"
  /// `CONNECT_LINK_HOST`.
  static let host = "connect"
  /// `String(CONNECT_LINK_FORMAT_VERSION)`: `v` must equal this string exactly.
  static let formatVersion = "1"
  /// `KNOWN_LINK_PARAMS`. Informational: parsing keeps known and unknown names alike.
  static let knownParameters: [String] = ["pair"]
  /// `RESERVED_LINK_PARAMS`: never copied into `extras`.
  static let reservedParameters: Set<String> = ["v", "url"]

  /// `LINK_PARAM_NAME_PATTERN` = `^[a-z][a-z0-9-]{0,31}$`. The producers' grammar; the reader does not filter by it.
  /// Exposed so a parameter broker can validate claimed names at registration.
  static func isValidParameterName(_ name: String) -> Bool {
    let s = Array(name.unicodeScalars)
    guard (1...32).contains(s.count), ("a"..."z").contains(s[0]) else { return false }
    return s.dropFirst().allSatisfy { ("a"..."z").contains($0) || $0.isASCIIDigit || $0 == "-" }
  }
}

/// The scheme/host/port/credentials/path checks without materialising a URL.
enum LinkShape {
  /// Given the code points after `pulse:`, returns the query (without `?`, before any `#`; empty when absent), or
  /// nil when the link is not `pulse://connect` with no port, credentials or path.
  ///
  /// Why this equals the reference's checks: when the host is `connect`, the only way the WHATWG parse can fail is
  /// an invalid port, and any non-empty port is refused anyway; path, query and fragment parsing never fail. Every
  /// other parse failure has a host other than `connect` and is `wrong-scheme` either way.
  static func query(afterScheme rest: Scalars) -> Scalars? {
    // Non-special scheme: an authority exists only after exactly "//". `pulse:connect?…` has none.
    guard rest.count >= 2, rest[rest.startIndex] == "/", rest[rest.startIndex + 1] == "/" else { return nil }
    let start = rest.startIndex + 2
    let authorityEnd = rest[start...].firstIndex { $0 == "/" || $0 == "?" || $0 == "#" } ?? rest.endIndex
    guard let authority = Authority.split(rest[start..<authorityEnd]),
          !authority.hasCredentials,
          authority.port?.isEmpty ?? true,                                 // an empty port is allowed
          asciiLowercased(authority.host) == ConnectLinkConstants.host     // opaque host: compared raw, no decoding
    else { return nil }
    let afterAuthority = rest[authorityEnd...]
    let fragmentStart = afterAuthority.firstIndex(of: "#") ?? afterAuthority.endIndex
    let beforeFragment = afterAuthority[afterAuthority.startIndex..<fragmentStart]
    let queryStart = beforeFragment.firstIndex(of: "?")
    let path = beforeFragment[beforeFragment.startIndex..<(queryStart ?? beforeFragment.endIndex)]
    let segments = PathNormaliser.segments(path, special: false)
    guard segments.isEmpty || segments == [""] else { return nil }       // pathname "" or "/"
    guard let queryStart else { return beforeFragment[beforeFragment.endIndex...] }
    return beforeFragment[(queryStart + 1)...]
  }
}

/// WHATWG `application/x-www-form-urlencoded` parser (what `URLSearchParams` iterates).
enum FormURLEncoded {
  /// One decoded name/value pair, in input order.
  struct Pair: Sendable, Equatable {
    let name: String
    let value: String
  }

  /// Splits on `&`, skipping empty sequences; splits each at its first `=` (no `=` gives value ""); decodes both.
  static func parse(_ query: Scalars) -> [Pair] {
    query.split(separator: "&", omittingEmptySubsequences: true).map { sequence in
      let eq = sequence.firstIndex(of: "=")
      let name = eq.map { sequence[sequence.startIndex..<$0] } ?? sequence
      let value = eq.map { sequence[($0 + 1)...] } ?? sequence[sequence.endIndex...]
      return Pair(name: decode(name), value: decode(value))
    }
  }

  /// `+` to space, percent-decode, then UTF-8 decode without BOM handling, replacing invalid sequences with U+FFFD
  /// (`String(decoding:as:)` has exactly this behaviour).
  static func decode(_ s: Scalars) -> String {
    String(decoding: PercentEncoding.percentDecode(s, plusAsSpace: true), as: UTF8.self)
  }
}

extension ConnectLink {
  /// The contract's client-side validation (CONTRACT.md "Connect link"; `parseConnectLink` in
  /// `packages/web-data/src/contract/connect-link.ts`). Pure and total; no length limit; no network access.
  ///
  /// Checks, first failure wins: the link is `pulse://connect` with no port, credentials or path (`.wrongScheme`);
  /// exactly one `v` equal to `1` (`.unsupportedVersion`); a non-empty first `url` (`.missingURL`); exactly one `url`
  /// (`.malformedURL`); the `url` normalises (`.notHTTPS` when not HTTPS, otherwise `.malformedURL`). Every other
  /// parameter is kept in `extras`.
  public static func parse(_ string: String) -> Result<ConnectLink, LinkRejection> {
    let scalars = URLInput.preprocess(string)
    guard let split = URLInput.splitScheme(scalars),
          split.scheme == ConnectLinkConstants.scheme,
          let query = LinkShape.query(afterScheme: split.rest)
    else { return .failure(.wrongScheme) }
    let pairs = FormURLEncoded.parse(query)
    let versions = pairs.filter { $0.name == "v" }
    guard versions.count == 1, versions[0].value == ConnectLinkConstants.formatVersion else {
      return .failure(.unsupportedVersion)
    }
    let urls = pairs.filter { $0.name == "url" }
    guard let first = urls.first, !first.value.isEmpty else { return .failure(.missingURL) }
    guard urls.count == 1 else { return .failure(.malformedURL) }
    let baseURL: URL
    switch AddressNormaliser.normaliseBase(first.value) {
    case .success(let url): baseURL = url
    case .failure(.notHTTPS): return .failure(.notHTTPS)
    case .failure(.unparseable), .failure(.credentials), .failure(.loopback): return .failure(.malformedURL)
    }
    var extras: [String: String] = [:]
    for pair in pairs where !ConnectLinkConstants.reservedParameters.contains(pair.name) && extras[pair.name] == nil {
      extras[pair.name] = pair.value
    }
    return .success(ConnectLink(baseURL: baseURL, extras: extras))
  }
}
