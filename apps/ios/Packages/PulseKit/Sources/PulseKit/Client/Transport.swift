import Foundation

/// Which schemes a `PulseClient` or `EventStream` may use.
public enum TransportPolicy: Sendable, Hashable {
  /// HTTPS only, system trust. The only policy in Release builds.
  case httpsOnly
  #if DEBUG
  /// HTTPS, plus `http` to exactly these loopback host:port pairs. Injected by DebugSupport only.
  case debug(DebugTransportAllowance)
  #endif
}

extension TransportPolicy {
  /// `true` when this policy allows requests to `url`. Shared by `PulseClient` and `EventStream`.
  ///
  /// - `.httpsOnly`: the scheme is `https`, a host is present, and the URL has no user or password.
  /// - `.debug(a)` (DEBUG builds only): the `.httpsOnly` rule, or `a.admits(url)`.
  func admits(_ url: URL) -> Bool {
    guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
          let host = parts.host, !host.isEmpty,
          parts.user == nil, parts.password == nil
    else { return false }
    let isHTTPS = parts.scheme?.lowercased() == "https"
    switch self {
    case .httpsOnly:
      return isHTTPS
    #if DEBUG
    case .debug(let allowance):
      return isHTTPS || allowance.admits(url)
    #endif
    }
  }
}

/// The configuration every client-owned request session uses.
///
/// Ephemeral (no disk cache, no persistent cookies), no response cache at all, no cookies or stored credentials,
/// a bounded idle timeout, and no waiting for connectivity, so an offline device fails at once.
enum ClientSessionConfiguration {
  /// A fresh configuration. Tests build stub sessions from it (adding `protocolClasses`) so stubbed and real
  /// sessions differ only in transport.
  static func make() -> URLSessionConfiguration {
    let c = URLSessionConfiguration.ephemeral
    c.timeoutIntervalForRequest = Timing.readTimeout.timeInterval
    c.requestCachePolicy = .reloadIgnoringLocalCacheData
    c.urlCache = nil
    c.httpShouldSetCookies = false
    c.httpCookieAcceptPolicy = .never
    c.httpCookieStorage = nil
    c.urlCredentialStorage = nil
    c.waitsForConnectivity = false
    c.httpAdditionalHeaders = nil
    return c
  }
}

#if DEBUG
/// The debug-only `http` allowance. Never built from a connect link or manual entry.
public struct DebugTransportAllowance: Sendable, Hashable {
  /// Loopback `(host, port)` pairs allowed over plain HTTP.
  public let loopbackEndpoints: Set<LoopbackEndpoint>

  /// Creates an allowance for exactly `loopbackEndpoints`.
  public init(loopbackEndpoints: Set<LoopbackEndpoint>) {
    self.loopbackEndpoints = loopbackEndpoints
  }

  /// One loopback listener.
  public struct LoopbackEndpoint: Sendable, Hashable {
    /// A loopback host literal (for example `127.0.0.1`), lower-cased.
    public let host: String
    /// The listener's port.
    public let port: Int

    /// Creates an endpoint; `host` is lower-cased.
    public init(host: String, port: Int) {
      self.host = host.lowercased()
      self.port = port
    }
  }

  /// The loopback hosts the allowance can ever admit, whatever the set holds (defence in depth).
  static let loopbackHosts: Set<String> = ["127.0.0.1", "::1", "localhost"]

  /// `true` when `url` is `http`, its host is loopback, and `(host, port)` is in `loopbackEndpoints`.
  /// A URL with no explicit port is never admitted.
  public func admits(_ url: URL) -> Bool {
    guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
          parts.scheme?.lowercased() == "http",
          let host = parts.host?.lowercased(), Self.loopbackHosts.contains(host),
          let port = parts.port,
          parts.user == nil, parts.password == nil
    else { return false }
    return loopbackEndpoints.contains(LoopbackEndpoint(host: host, port: port))
  }
}
#endif
