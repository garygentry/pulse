import Foundation
import PulseKit

/// The `pulse://open/<path>?…` grammar for Monitoring routes.
///
/// Values arrive already decoded by the foundation router (`+` is space, then percent-decoding). `parse` validates
/// them, and `encode` produces values in the same decoded form, so `parse(encode(r)) == .success(r)` for every route
/// this module can produce. Every function is pure and total; nothing traps on untrusted input.
public enum MonitoringRouteGrammar {
  /// Route paths. All match the router's segment grammar `[a-z][a-z0-9-]{0,31}`.
  public enum Path {
    public static let alert = "alert"
    public static let target = "target"
    public static let alerts = "alerts"
    public static let estate = "estate"
    public static let timeline = "timeline"
    /// Registration order.
    public static let all: [String] = [alert, target, alerts, estate, timeline]
  }

  /// Parameter keys that are not facet keys. Facet keys are `Facet.queryKey`. Every `RouteParameterError.name` is
  /// one of these, one of the facet keys, or `path`; it is never text taken from the input.
  public enum Key {
    public static let fp = "fp", kind = "kind", id = "id", tab = "tab", target = "target", range = "range", sel = "sel"
    /// Reported only when `parse` is called with an unregistered path (unreachable through the router).
    public static let path = "path"
  }

  /// Bounds on untrusted input.
  public enum Limits {
    /// The Alertmanager fingerprint pattern `^[0-9a-f]{16}$`.
    public static let fingerprintLength = 16
    /// `id`, `target` and `sel`, in UTF-8 bytes (the web's selection id limit).
    public static let maxIDBytes = 512
    /// Distinct values in one facet parameter, after dropping empty elements.
    public static let maxFacetValues = 64
    /// One facet value, in UTF-8 bytes (an `endpoint:` alias of a 512-byte id fits).
    public static let maxFacetValueBytes = 1024
    /// One facet parameter's whole raw value, in UTF-8 bytes, checked before splitting.
    public static let maxFacetParamBytes = 4096
    /// A built URL, in UTF-8 bytes. Equal to the router's app-route length limit.
    public static let maxURLBytes = 2048
  }

  static let endpointPrefix = "endpoint:"
  static let facetDelimiter: Character = ","
  static let selPrefixes = ["host:", "svc:"]

  // MARK: Parse

  /// Validates `params` for `path`. The first failing check, in parameter order, decides the error. Keys not
  /// listed for `path` are ignored.
  public static func parse(path: String, params: [String: String]) -> Result<MonitoringRoute, RouteParameterError> {
    switch path {
    case Path.alert: parseAlert(params)
    case Path.target: parseTarget(params)
    case Path.alerts: parseAlerts(params)
    case Path.estate: parseEstate(params)
    case Path.timeline: parseTimeline(params)
    default: .failure(RouteParameterError(name: Key.path))
    }
  }

  private static func parseAlert(_ params: [String: String]) -> Result<MonitoringRoute, RouteParameterError> {
    guard let fp = params[Key.fp], isFingerprint(fp) else { return .failure(RouteParameterError(name: Key.fp)) }
    return .success(.alert(fingerprint: fp))
  }

  private static func parseTarget(_ params: [String: String]) -> Result<MonitoringRoute, RouteParameterError> {
    guard let raw = params[Key.kind], let kind = TargetKey.Kind(rawValue: raw) else {
      return .failure(RouteParameterError(name: Key.kind))
    }
    guard let id = params[Key.id], isValidID(id) else { return .failure(RouteParameterError(name: Key.id)) }
    return .success(.target(TargetKey(kind: kind, id: id)))
  }

  private static func parseAlerts(_ params: [String: String]) -> Result<MonitoringRoute, RouteParameterError> {
    var tab = AlertsTab.firing
    if let raw = present(params[Key.tab]) {
      guard let parsed = AlertsTab(rawValue: raw) else { return .failure(RouteParameterError(name: Key.tab)) }
      tab = parsed
    }
    var values: [Facet: Set<String>] = [:]
    for facet in Facet.allCases {
      let allowed: Set<String>? = facet == .ack ? [AlertFacets.acked, AlertFacets.unacked] : nil
      switch facetValues(params[facet.queryKey], key: facet.queryKey, allowed: allowed) {
      case .failure(let error): return .failure(error)
      case .success(let set): if !set.isEmpty { values[facet] = set }
      }
    }
    if let target = present(params[Key.target]) {
      guard isValidID(target) else { return .failure(RouteParameterError(name: Key.target)) }
      values[.hostService, default: []].formUnion(expandTargetAlias(target))
    }
    return .success(.alerts(tab: tab, filters: FacetSelection(values: values)))
  }

  private static func parseEstate(_ params: [String: String]) -> Result<MonitoringRoute, RouteParameterError> {
    guard let raw = present(params[Key.tab]) else { return .success(.estate(tab: .inventory)) }
    guard let tab = EstateTab(rawValue: raw) else { return .failure(RouteParameterError(name: Key.tab)) }
    return .success(.estate(tab: tab))
  }

  private static func parseTimeline(_ params: [String: String]) -> Result<MonitoringRoute, RouteParameterError> {
    var range = RangeID.h24
    if let raw = present(params[Key.range]) {
      guard let parsed = RangeID(rawValue: raw) else { return .failure(RouteParameterError(name: Key.range)) }
      range = parsed
    }
    var selected: String?
    if let raw = present(params[Key.sel]) {
      let sel = normaliseLegacyRef(raw)
      guard sel.utf8.count <= Limits.maxIDBytes, !hasControlCharacter(sel),
            selPrefixes.contains(where: { sel.hasPrefix($0) && sel.utf8.count > $0.utf8.count })
      else { return .failure(RouteParameterError(name: Key.sel)) }
      selected = sel
    }
    return .success(.timeline(range: range, selected: selected))
  }

  // MARK: Value checks

  /// `true` when any Unicode scalar is in general category Cc (U+0000–U+001F, U+007F–U+009F).
  static func hasControlCharacter(_ value: String) -> Bool {
    value.unicodeScalars.contains { $0.properties.generalCategory == .control }
  }

  /// An id-like value: 1…`Limits.maxIDBytes` UTF-8 bytes, no control character.
  static func isValidID(_ value: String) -> Bool {
    let bytes = value.utf8.count
    return bytes >= 1 && bytes <= Limits.maxIDBytes && !hasControlCharacter(value)
  }

  /// `true` when `value` is exactly 16 lowercase hex digits.
  static func isFingerprint(_ value: String) -> Bool {
    let bytes = Array(value.utf8)
    return bytes.count == Limits.fingerprintLength && bytes.allSatisfy {
      ($0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9")) || ($0 >= UInt8(ascii: "a") && $0 <= UInt8(ascii: "f"))
    }
  }

  /// Splits a facet parameter, or reports `key`. `nil` or `""` → `.success([])`; empty elements are dropped.
  static func facetValues(_ raw: String?, key: String, allowed: Set<String>? = nil)
    -> Result<Set<String>, RouteParameterError> {
    guard let raw, !raw.isEmpty else { return .success([]) }
    guard raw.utf8.count <= Limits.maxFacetParamBytes else { return .failure(RouteParameterError(name: key)) }
    var values = Set<String>()
    for element in raw.split(separator: facetDelimiter, omittingEmptySubsequences: true) {
      let value = String(element)
      guard value.utf8.count <= Limits.maxFacetValueBytes, !hasControlCharacter(value) else {
        return .failure(RouteParameterError(name: key))
      }
      if let allowed, !allowed.contains(value) { return .failure(RouteParameterError(name: key)) }
      values.insert(value)
    }
    guard values.count <= Limits.maxFacetValues else { return .failure(RouteParameterError(name: key)) }
    return .success(values)
  }

  /// `nil` for an absent or empty optional value.
  static func present(_ value: String?) -> String? {
    guard let value, !value.isEmpty else { return nil }
    return value
  }

  // MARK: Encode

  /// The canonical path and decoded params for `route`. `tab` and `range` are always emitted; facet values are
  /// sorted by UTF-16 code units; the `target` alias is never emitted (`hs` is canonical).
  public static func encode(_ route: MonitoringRoute) -> (path: String, params: [String: String]) {
    switch route {
    case .alert(let fingerprint):
      return (Path.alert, [Key.fp: fingerprint])
    case .target(let key):
      return (Path.target, [Key.kind: key.kind.rawValue, Key.id: key.id])
    case .alerts(let tab, let filters):
      var params = [Key.tab: tab.rawValue]
      for facet in Facet.allCases {
        guard let values = filters.values[facet], !values.isEmpty else { continue }
        params[facet.queryKey] = values.sorted(by: utf16Ascending).joined(separator: String(facetDelimiter))
      }
      return (Path.alerts, params)
    case .estate(let tab):
      return (Path.estate, [Key.tab: tab.rawValue])
    case .timeline(let range, let selected):
      var params = [Key.range: range.rawValue]
      if let selected { params[Key.sel] = selected }
      return (Path.timeline, params)
    }
  }

  /// JavaScript's default sort order (UTF-16 code units), so app and web links for one selection are identical.
  static func utf16Ascending(_ lhs: String, _ rhs: String) -> Bool {
    lhs.utf16.lexicographicallyPrecedes(rhs.utf16)
  }

  /// The canonical key order per path.
  static func canonicalKeys(for path: String) -> [String] {
    switch path {
    case Path.alert: [Key.fp]
    case Path.target: [Key.kind, Key.id]
    case Path.alerts: [Key.tab] + Facet.allCases.map(\.queryKey)
    case Path.estate: [Key.tab]
    case Path.timeline: [Key.range, Key.sel]
    default: []
    }
  }

  // MARK: Query and URL

  /// A percent-encoded query string (no leading `?`): the path's canonical keys first, then any other keys in
  /// UTF-16 order. Unreserved characters and `,` `:` `/` are kept; every other byte becomes upper-case `%XX`.
  public static func query(path: String, params: [String: String]) -> String {
    let canonical = canonicalKeys(for: path)
    let extra = params.keys.filter { !canonical.contains($0) }.sorted(by: utf16Ascending)
    return (canonical + extra).compactMap { key in
      params[key].map { "\(percentEncode(key))=\(percentEncode($0))" }
    }.joined(separator: "&")
  }

  /// `pulse://open/<path>?<query>[&server=<server>]`, or `nil` when it would exceed `Limits.maxURLBytes`.
  /// `server` is a server id's description.
  public static func url(for route: MonitoringRoute, server: String?) -> URL? {
    let (path, params) = encode(route)
    var text = "pulse://open/\(path)"
    let query = query(path: path, params: params)
    var parts = query.isEmpty ? [] : [query]
    if let server { parts.append("server=\(percentEncode(server))") }
    if !parts.isEmpty { text += "?" + parts.joined(separator: "&") }
    guard text.utf8.count <= Limits.maxURLBytes else { return nil }
    return URL(string: text)
  }

  private static let hexDigits = Array("0123456789ABCDEF".utf8)

  /// UTF-8 percent-encoding keeping RFC 3986 unreserved characters plus `,` `:` `/`.
  static func percentEncode(_ value: String) -> String {
    var bytes: [UInt8] = []
    bytes.reserveCapacity(value.utf8.count)
    for byte in value.utf8 {
      if isKept(byte) {
        bytes.append(byte)
      } else {
        bytes.append(UInt8(ascii: "%"))
        bytes.append(hexDigits[Int(byte >> 4)])
        bytes.append(hexDigits[Int(byte & 0x0F)])
      }
    }
    return String(decoding: bytes, as: UTF8.self)
  }

  private static func isKept(_ byte: UInt8) -> Bool {
    switch byte {
    case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
      UInt8(ascii: "0")...UInt8(ascii: "9"):
      true
    case UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "_"), UInt8(ascii: "~"),
      UInt8(ascii: ","), UInt8(ascii: ":"), UInt8(ascii: "/"):
      true
    default:
      false
    }
  }

  // MARK: Target alias and legacy refs

  /// The `hs` values a `target=<id>` alias can mean: `[id, "endpoint:" + id]`.
  public static func expandTargetAlias(_ id: String) -> [String] {
    [id, endpointPrefix + id]
  }

  /// For every pair `{v, "endpoint:" + v}` in `filters[.hostService]`, keeps the members in `available`, or `v`
  /// alone when neither is in it or `available` is `nil`. Other values and facets are unchanged.
  public static func resolveTargetAlias(_ filters: FacetSelection, available: Set<String>?) -> FacetSelection {
    guard let original = filters.values[.hostService], !original.isEmpty else { return filters }
    var hs = original
    for value in original.sorted(by: utf16Ascending) {
      let endpoint = endpointPrefix + value
      guard hs.contains(value), hs.contains(endpoint) else { continue }
      let present = [value, endpoint].filter { available?.contains($0) == true }
      hs.subtract([value, endpoint])
      hs.formUnion(present.isEmpty ? [value] : present)
    }
    var result = filters
    result.values[.hostService] = hs
    return result
  }

  /// Legacy double-prefixed refs: `host:host:x` → `host:x`, `service:svc:x` → `svc:x`; any other value is unchanged.
  public static func normaliseLegacyRef(_ ref: String) -> String {
    for (legacy, canonical) in [("host:host:", "host:"), ("service:svc:", "svc:")] where ref.hasPrefix(legacy) {
      return canonical + ref.dropFirst(legacy.count)
    }
    return ref
  }

  // MARK: Push targets

  /// Where a push payload's target (`screen`, optional `fingerprint`) leads. A missing or non-pattern alert
  /// fingerprint opens the Firing list; `home` and unknown screens open the Overview root.
  public static func pushRoute(screen: String, fingerprint: String?) -> PushTargetRoute {
    switch screen {
    case "alert":
      if let fingerprint, isFingerprint(fingerprint) { return .route(.alert(fingerprint: fingerprint)) }
      return .route(.alerts(tab: .firing, filters: .none))
    case "alerts":
      return .route(.alerts(tab: .firing, filters: .none))
    default:
      return .home
    }
  }
}
