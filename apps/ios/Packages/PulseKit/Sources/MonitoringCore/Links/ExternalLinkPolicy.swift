import Foundation
import PulseKit

/// An external link shown in target detail.
public struct ExternalLink: Sendable, Equatable, Identifiable {
  /// The link's kind: the Grafana link or the ingress URL.
  public enum Kind: String, Sendable { case grafana, ingress }
  /// `kind`; a target has at most one link of each kind.
  public var id: Kind { kind }
  /// Which link this is.
  public let kind: Kind
  /// `nil` when `ExternalLinkPolicy.openable` rejected the raw value; the row then shows "link unavailable".
  public let url: URL?

  public init(kind: Kind, url: URL?) {
    self.kind = kind
    self.url = url
  }
}

/// Which server-provided URLs may be opened: absolute `http`/`https` URLs with a host and no credentials.
public enum ExternalLinkPolicy {
  /// The URL for `raw` when it parses as given (no trimming or rewriting), its scheme is `http` or `https` in any
  /// case, it has a non-empty host and carries no user or password; otherwise `nil`.
  public static func openable(_ raw: String) -> URL? {
    guard !raw.isEmpty, let url = URL(string: raw) else { return nil }
    guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
    guard let host = url.host(percentEncoded: true), !host.isEmpty else { return nil }
    guard url.user(percentEncoded: true) == nil, url.password(percentEncoded: true) == nil else { return nil }
    return url
  }
}
