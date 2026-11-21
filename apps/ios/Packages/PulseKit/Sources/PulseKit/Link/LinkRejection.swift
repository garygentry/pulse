import Foundation

extension LinkRejection {
  /// The `ConnectLinkRejection` string used as `rejection` in `contract/index.json`: `wrong-scheme`,
  /// `unsupported-version`, `missing-url`, `malformed-url`, `not-https`.
  public var fixtureName: String {
    switch self {
    case .wrongScheme: "wrong-scheme"
    case .unsupportedVersion: "unsupported-version"
    case .missingURL: "missing-url"
    case .malformedURL: "malformed-url"
    case .notHTTPS: "not-https"
    }
  }
}

extension BaseRefusal {
  /// The reference's `ConnectLinkRefusal` string, for parity tests. Internal: refusals have no index entries.
  var contractName: String {
    switch self {
    case .unparseable: "unparseable"
    case .credentials: "credentials"
    case .notHTTPS: "not-https"
    case .loopback: "loopback"
    }
  }
}
