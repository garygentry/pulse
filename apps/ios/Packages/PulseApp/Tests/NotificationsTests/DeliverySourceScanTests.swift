import Foundation
import PulseTestSupport
import Testing

/// Source rules for delivery: no per-identifier removal, no `badgeCount`, and the notification center's `add(` only
/// in Debug code.
@Suite("DeliverySourceScan")
struct DeliverySourceScanTests {
  static let directory = "Packages/PulseApp/Sources/Notifications"

  /// Lines of `text` (1-based) that sit outside any `#if DEBUG` branch and match `pattern`.
  static func releaseLines(in text: String, matching pattern: Regex<Substring>) -> [Int] {
    // One entry per open `#if`: whether the current branch is Debug-only.
    var stack: [Bool] = []
    var hits: [Int] = []
    for (i, raw) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
      let line = raw.trimmingCharacters(in: .whitespaces)
      if line.hasPrefix("#if ") {
        stack.append(line == "#if DEBUG")
      } else if line.hasPrefix("#elseif") || line.hasPrefix("#else") {
        if !stack.isEmpty { stack[stack.count - 1] = false }
      } else if line.hasPrefix("#endif") {
        _ = stack.popLast()
      } else if !stack.contains(true), raw.contains(pattern) {
        hits.append(i + 1)
      }
    }
    return hits
  }

  @Test("No per-identifier removal and no badgeCount under Notifications")
  func forbiddenCalls() throws {
    let files = try SourceTree.swiftFiles(under: Self.directory)
    #expect(!files.isEmpty)
    for file in files {
      #expect(!file.text.contains("removeDeliveredNotifications(withIdentifiers"), "\(file.path)")
      #expect(!file.text.contains("badgeCount"), "\(file.path)")
    }
  }

  @Test("The notification center's add( appears only inside #if DEBUG")
  func addOnlyInDebug() throws {
    let pattern = /(?:\.|func\s+)add\(/
    var offenders: [String] = []
    for file in try SourceTree.swiftFiles(under: Self.directory) {
      offenders += Self.releaseLines(in: file.text, matching: pattern).map { "\(file.path):\($0)" }
    }
    #expect(offenders.isEmpty, "\(offenders)")
  }

  @Test("The scan catches a release add( and honours #else and nesting")
  func scanCanFail() {
    let pattern = /(?:\.|func\s+)add\(/
    let text = """
      func a() { center.add(r) }
      #if DEBUG
      func add(_ r: R) {}
      #if os(iOS)
      x.add(r)
      #endif
      #else
      y.add(r)
      #endif
      """
    #expect(Self.releaseLines(in: text, matching: pattern) == [1, 8])
  }
}
