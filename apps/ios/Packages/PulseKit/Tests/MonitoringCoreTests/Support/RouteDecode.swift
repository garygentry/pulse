import Foundation

/// The foundation router's query decoding, restated for tests (the router's parser is internal to AppShell): split
/// on `&`, split each pair at the first `=`, `+` becomes a space, then percent-decoding; a pair that fails to decode
/// or whose name is not a route name is dropped, and the first occurrence of a name wins.
enum RouteDecode {
  static func parseQuery(_ query: String) -> [String: String] {
    guard !query.isEmpty else { return [:] }
    var params: [String: String] = [:]
    for pair in query.split(separator: "&", omittingEmptySubsequences: true) {
      let rawName: Substring
      let rawValue: Substring
      if let equals = pair.firstIndex(of: "=") {
        rawName = pair[..<equals]
        rawValue = pair[pair.index(after: equals)...]
      } else {
        rawName = pair
        rawValue = ""
      }
      guard let name = formDecode(rawName), let value = formDecode(rawValue), isValidName(name) else { continue }
      if params[name] == nil { params[name] = value }
    }
    return params
  }

  private static func formDecode(_ raw: Substring) -> String? {
    raw.replacingOccurrences(of: "+", with: " ").removingPercentEncoding
  }

  /// `^[a-z][a-z0-9-]{0,31}$`.
  private static func isValidName(_ name: String) -> Bool {
    let bytes = Array(name.utf8)
    guard let first = bytes.first, bytes.count <= 32, first >= 97, first <= 122 else { return false }
    return bytes.allSatisfy { ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || $0 == UInt8(ascii: "-") }
  }
}
