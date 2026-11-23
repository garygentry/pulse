import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("SilenceResolution")
struct SilenceResolutionTests {
  typealias B = AlertsBuilders

  @Test("matched follows silencedBy order and repeats duplicates")
  func order() {
    let silences = [B.silence("a"), B.silence("b"), B.silence("c")]
    let alert = B.alert("1", silencedBy: ["c", "a", "c"])
    let resolution = SilenceResolution.resolve(alert, silences: silences)
    #expect(resolution.matched.map(\.id) == ["c", "a", "c"])
    #expect(resolution.missingCount == 0)
  }

  @Test("missingCount counts each absent occurrence")
  func missing() {
    let alert = B.alert("1", silencedBy: ["x", "a", "x", "y"])
    let resolution = SilenceResolution.resolve(alert, silences: [B.silence("a")])
    #expect(resolution.matched.map(\.id) == ["a"])
    #expect(resolution.missingCount == 3)
    let none = SilenceResolution.resolve(alert, silences: [])
    #expect(none.matched.isEmpty)
    #expect(none.missingCount == 4)
    let empty = SilenceResolution.resolve(B.alert("2"), silences: [B.silence("a")])
    #expect(empty == SilenceResolution(matched: [], missingCount: 0))
  }

  @Test("Duplicate silence ids resolve to the last")
  func duplicateIDs() {
    let silences = [B.silence("a", comment: "first"), B.silence("a", comment: "last")]
    let resolution = SilenceResolution.resolve(B.alert("1", silencedBy: ["a"]), silences: silences)
    #expect(resolution.matched.map(\.comment) == ["last"])
  }

  @Test("matcherExpression for all four operators, value unescaped")
  func operators() {
    let cases: [(Bool, Bool, String)] = [(true, false, "="), (false, false, "!="), (true, true, "=~"),
                                         (false, true, "!~")]
    for (isEqual, isRegex, op) in cases {
      let matcher = SilenceMatcher(isEqual: isEqual, isRegex: isRegex, name: "host", value: "web\"0[12]\\.x")
      #expect(SilenceResolution.matcherExpression(matcher) == "host\(op)\"web\"0[12]\\.x\"")
    }
  }
}
