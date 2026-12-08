import Foundation
import PulseKit
import Testing
@testable import NotificationsCore

/// A hand-built `userInfo`, labelled for test output.
struct MalformedInput: @unchecked Sendable, CustomTestStringConvertible {
  let name: String
  let userInfo: [AnyHashable: Any]
  var testDescription: String { name }
}

@Suite("PayloadInterpreter rejects malformed userInfo without trapping")
struct PayloadMalformedTests {
  static func replacingPulse(_ key: String, with value: Any) -> [AnyHashable: Any] {
    var info = PayloadFixtures.payload()
    var pulse = info["pulse"] as? [String: Any] ?? [:]
    pulse[key] = value
    info["pulse"] = pulse
    return info
  }

  static let undecodableInputs: [MalformedInput] = {
    var noPulse = PayloadFixtures.payload()
    noPulse["pulse"] = nil
    var stringAlert = PayloadFixtures.payload()
    stringAlert["aps"] = ["alert": "ExampleHostDown", "badge": 3]
    var date = PayloadFixtures.payload()
    date["sentAt"] = NSDate(timeIntervalSince1970: 0)
    var nan = PayloadFixtures.payload()
    nan["score"] = Double.nan
    var infinity = PayloadFixtures.payload()
    infinity["score"] = Double.infinity
    var nonStringKey = PayloadFixtures.payload()
    nonStringKey[AnyHashable(1)] = "x"
    var nestedArrays = PayloadFixtures.payload()
    nestedArrays["pulse"] = [[[1, 2], [3]], [[4]]]
    var vMissing = PayloadFixtures.payload()
    if var pulse = vMissing["pulse"] as? [String: Any] { pulse["v"] = nil; vMissing["pulse"] = pulse }
    return [
      MalformedInput(name: "empty", userInfo: [:]),
      MalformedInput(name: "no pulse", userInfo: noPulse),
      MalformedInput(name: "aps.alert is a string", userInfo: stringAlert),
      MalformedInput(name: "kind is a number", userInfo: replacingPulse("kind", with: 3)),
      MalformedInput(name: "v is a string", userInfo: replacingPulse("v", with: "1")),
      MalformedInput(name: "v missing", userInfo: vMissing),
      MalformedInput(name: "NSDate value", userInfo: date),
      MalformedInput(name: "Double.nan", userInfo: nan),
      MalformedInput(name: "Double.infinity", userInfo: infinity),
      MalformedInput(name: "non-string key", userInfo: nonStringKey),
      MalformedInput(name: "non-string key only", userInfo: [AnyHashable(1): "x"]),
      MalformedInput(name: "pulse is nested arrays", userInfo: nestedArrays),
      MalformedInput(name: "top-level nested arrays", userInfo: ["aps": [[["a"]]], "pulse": [[1]]]),
    ]
  }()

  @Test("Undecodable inputs give .undecodable with destination .home", arguments: undecodableInputs)
  func undecodable(_ input: MalformedInput) {
    let n = PayloadFixtures.interpret(input.userInfo)
    #expect(n.kind == .undecodable)
    #expect(n.destination == .home)
    #expect(n.decodeOutcome == .undecodable)
    #expect(n.title == nil && n.body == nil && n.severity == nil && n.status == nil)
    #expect(n.badge == nil && n.collapseId == nil && n.formatVersion == nil && n.fallbacks.isEmpty)
    #expect(n.deliveredAt == PayloadFixtures.deliveredAt)
    #expect(PayloadSnapshot(n) == nil)
  }

  @Test("The input table is non-empty")
  func inputsNonEmpty() { #expect(Self.undecodableInputs.count >= 10) }

  @Test("A 1 MB body decodes and is truncated to 512 bytes")
  func oneMegabyteBody() {
    let body = String(repeating: "x", count: 1_048_576)
    let n = PayloadFixtures.interpret(PayloadFixtures.payload(body: body))
    #expect(n.kind == .alert)
    #expect(n.body?.utf8.count == PushLimits.bodyBytes)
    #expect(n.fallbacks == [.bodyTruncated])
  }

  @Test("Nested arrays in an unknown member are ignored")
  func nestedArraysInExtraMember() {
    var info = PayloadFixtures.payload()
    info["extra"] = [[[1, [2, [3]]]], ["a"]]
    let n = PayloadFixtures.interpret(info)
    #expect(n.kind == .alert)
    #expect(n.fallbacks.isEmpty)
  }

  @Test("kind alert without pulse.alert falls back to unknown/firing")
  func missingAlertInfo() {
    let n = PayloadFixtures.interpret(PayloadFixtures.payload(alertFingerprint: nil, includeAlert: false))
    #expect(n.kind == .alert)
    #expect(n.severity == .unknown)
    #expect(n.status == .firing)
    #expect(n.fallbacks == [.missingAlertInfo])
    #expect(n.destination == .alert(fingerprint: "0000000000000001"))
  }

  @Test("A collapse id longer than 64 bytes is cut")
  func longCollapseId() {
    let n = PayloadFixtures.interpret(PayloadFixtures.payload(collapseId: String(repeating: "c", count: 100)))
    #expect(n.collapseId?.utf8.count == 64)
  }
}

/// A fingerprint input and whether it must route to alert detail.
struct FingerprintCase: Sendable, CustomTestStringConvertible {
  let label: String
  let value: String?
  let valid: Bool
  var testDescription: String { label }
}

@Suite("PayloadInterpreter validates fingerprints")
struct PayloadFingerprintTests {
  static let cases: [FingerprintCase] = [
    .init(label: "16 lowercase hex", value: "0000000000000001", valid: true),
    .init(label: "abcdef hex", value: "abcdef0123456789", valid: true),
    .init(label: "15 chars", value: "000000000000000", valid: false),
    .init(label: "17 chars", value: "00000000000000012", valid: false),
    .init(label: "uppercase", value: "000000000000000A", valid: false),
    .init(label: "non-hex", value: "000000000000000g", valid: false),
    .init(label: "trailing newline", value: "0000000000000001\n", valid: false),
    .init(label: "15 chars + newline", value: "000000000000001\n", valid: false),
    .init(label: "empty", value: "", valid: false),
    .init(label: "missing", value: nil, valid: false),
    .init(label: "fullwidth digit", value: "\u{FF10}000000000000001", valid: false),
    .init(label: "space", value: "00000000 0000001", valid: false),
  ]

  @Test("Only 16 lowercase hex characters reach .alert", arguments: cases)
  func fingerprint(_ c: FingerprintCase) {
    // `pulse.alert.fingerprint` is required on the wire, so "missing" omits the whole `pulse.alert` member.
    let n = PayloadFixtures.interpret(PayloadFixtures.payload(targetFingerprint: c.value, alertFingerprint: c.value,
                                                              includeAlert: c.value != nil))
    if c.valid, let value = c.value {
      #expect(n.destination == .alert(fingerprint: value))
      #expect(!n.fallbacks.contains(.fingerprint))
    } else {
      #expect(n.destination == .invalidAlert(hasSnapshot: true))
      #expect(n.fallbacks.contains(.fingerprint))
      #expect(PayloadSnapshot(n)?.fingerprint == nil)
    }
    #expect(PayloadInterpreter.validFingerprint(c.value) == (c.valid ? c.value : nil))
  }

  @Test("target.fingerprint wins; alert.fingerprint is the fallback")
  func precedence() {
    let targetWins = PayloadFixtures.interpret(PayloadFixtures.payload(targetFingerprint: "0000000000000002",
                                                                       alertFingerprint: "0000000000000003"))
    #expect(targetWins.destination == .alert(fingerprint: "0000000000000002"))
    let alertFallback = PayloadFixtures.interpret(PayloadFixtures.payload(targetFingerprint: nil,
                                                                          alertFingerprint: "0000000000000003"))
    #expect(alertFallback.destination == .alert(fingerprint: "0000000000000003"))
    let invalidTarget = PayloadFixtures.interpret(PayloadFixtures.payload(targetFingerprint: "XYZ",
                                                                          alertFingerprint: "0000000000000003"))
    #expect(invalidTarget.destination == .invalidAlert(hasSnapshot: true))
  }

  @Test("An invalid fingerprint with an empty title has no snapshot")
  func invalidWithoutTitle() {
    let n = PayloadFixtures.interpret(PayloadFixtures.payload(title: "", targetFingerprint: "XYZ",
                                                              alertFingerprint: "XYZ"))
    #expect(n.destination == .invalidAlert(hasSnapshot: false))
    #expect(PayloadSnapshot(n) == nil)
  }
}

/// One destination-table row.
struct DestinationCase: Sendable, CustomTestStringConvertible {
  let label: String
  let kind: String
  let screen: String
  let fingerprint: String?
  let title: String
  let expected: TapDestination
  var testDescription: String { label }
}

@Suite("PayloadInterpreter derives tap destinations")
struct PayloadDestinationTests {
  static let fp = "0000000000000001"
  static let cases: [DestinationCase] = [
    .init(label: "alert/alert/valid", kind: "alert", screen: "alert", fingerprint: fp, title: "T",
          expected: .alert(fingerprint: fp)),
    .init(label: "alert/alert/valid/empty title", kind: "alert", screen: "alert", fingerprint: fp, title: "",
          expected: .alert(fingerprint: fp)),
    .init(label: "alert/alert/invalid/title", kind: "alert", screen: "alert", fingerprint: "000000000000000A",
          title: "T", expected: .invalidAlert(hasSnapshot: true)),
    .init(label: "alert/alert/missing/title", kind: "alert", screen: "alert", fingerprint: nil, title: "T",
          expected: .invalidAlert(hasSnapshot: true)),
    .init(label: "alert/alert/invalid/empty title", kind: "alert", screen: "alert", fingerprint: "bad", title: "",
          expected: .invalidAlert(hasSnapshot: false)),
    .init(label: "alert/alerts", kind: "alert", screen: "alerts", fingerprint: "bad", title: "T", expected: .alerts),
    .init(label: "alert/home", kind: "alert", screen: "home", fingerprint: fp, title: "T", expected: .home),
    .init(label: "alert/unknown screen", kind: "alert", screen: "future-value", fingerprint: fp, title: "T",
          expected: .home),
    .init(label: "summary/alerts", kind: "summary", screen: "alerts", fingerprint: nil, title: "T",
          expected: .alerts),
    .init(label: "summary/home", kind: "summary", screen: "home", fingerprint: nil, title: "T", expected: .home),
    .init(label: "summary/alert", kind: "summary", screen: "alert", fingerprint: fp, title: "T", expected: .home),
    .init(label: "summary/unknown screen", kind: "summary", screen: "future-value", fingerprint: nil, title: "T",
          expected: .home),
    .init(label: "test/home", kind: "test", screen: "home", fingerprint: nil, title: "T", expected: .home),
    .init(label: "test/alerts", kind: "test", screen: "alerts", fingerprint: nil, title: "T", expected: .home),
    .init(label: "test/alert", kind: "test", screen: "alert", fingerprint: fp, title: "T", expected: .home),
    .init(label: "unknown kind/alert valid", kind: "future-value", screen: "alert", fingerprint: fp, title: "T",
          expected: .home),
    .init(label: "unknown kind/alerts", kind: "future-value", screen: "alerts", fingerprint: nil, title: "T",
          expected: .home),
  ]

  @Test("Destination table", arguments: cases)
  func destination(_ c: DestinationCase) {
    let info = PayloadFixtures.payload(kind: c.kind, title: c.title, screen: c.screen, targetFingerprint: c.fingerprint,
                                       alertFingerprint: c.fingerprint ?? "bad")
    let n = PayloadFixtures.interpret(info)
    #expect(n.destination == c.expected)
    #expect(n.fallbacks.contains(.targetScreen) == (c.screen == "future-value"))
  }

  @Test("Undecodable goes home")
  func undecodableGoesHome() {
    #expect(PayloadFixtures.interpret([:]).destination == .home)
  }

  @Test("Severity and status are nil for non-alert kinds even with pulse.alert present",
        arguments: ["summary", "test", "future-value"])
  func nonAlertKindsHaveNoSeverity(_ kind: String) {
    let n = PayloadFixtures.interpret(PayloadFixtures.payload(kind: kind))
    #expect(n.severity == nil)
    #expect(n.status == nil)
  }
}

/// A text-bound case.
struct TextCase: Sendable, CustomTestStringConvertible {
  let label: String
  let text: String
  let isTitle: Bool
  let expectedBytes: Int
  let truncated: Bool
  var testDescription: String { label }
}

@Suite("PayloadInterpreter bounds text on scalar boundaries")
struct PayloadTextTests {
  static func ascii(_ n: Int) -> String { String(repeating: "a", count: n) }
  static let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"  // 18 bytes

  static let cases: [TextCase] = [
    .init(label: "title 127", text: ascii(127), isTitle: true, expectedBytes: 127, truncated: false),
    .init(label: "title 128", text: ascii(128), isTitle: true, expectedBytes: 128, truncated: false),
    .init(label: "title 129", text: ascii(129), isTitle: true, expectedBytes: 128, truncated: true),
    .init(label: "title 127 + é", text: ascii(127) + "\u{E9}", isTitle: true, expectedBytes: 127, truncated: true),
    .init(label: "title 126 + emoji", text: ascii(126) + "\u{1F680}", isTitle: true, expectedBytes: 126,
          truncated: true),
    .init(label: "title ZWJ family across bound", text: ascii(120) + family, isTitle: true, expectedBytes: 127,
          truncated: true),
    .init(label: "body 511", text: ascii(511), isTitle: false, expectedBytes: 511, truncated: false),
    .init(label: "body 512", text: ascii(512), isTitle: false, expectedBytes: 512, truncated: false),
    .init(label: "body 513", text: ascii(513), isTitle: false, expectedBytes: 512, truncated: true),
    .init(label: "body 510 + emoji", text: ascii(510) + "\u{1F680}", isTitle: false, expectedBytes: 510,
          truncated: true),
  ]

  @Test("Byte bounds and truncation fallbacks", arguments: cases)
  func bounds(_ c: TextCase) {
    let info = c.isTitle ? PayloadFixtures.payload(title: c.text) : PayloadFixtures.payload(body: c.text)
    let n = PayloadFixtures.interpret(info)
    let out = (c.isTitle ? n.title : n.body) ?? ""
    #expect(out.utf8.count == c.expectedBytes)
    #expect(Array(c.text.unicodeScalars.prefix(out.unicodeScalars.count)) == Array(out.unicodeScalars))
    #expect(String(decoding: Array(out.utf8), as: UTF8.self) == out)
    #expect(!out.hasSuffix("\u{2026}") || c.text.hasSuffix("\u{2026}"))
    let flag: PayloadFallback = c.isTitle ? .titleTruncated : .bodyTruncated
    #expect(n.fallbacks.contains(flag) == c.truncated)
    #expect(n.fallbacks.subtracting([.titleTruncated, .bodyTruncated]).isEmpty)
  }

  @Test("An empty title becomes nil; an empty body stays empty")
  func emptyText() {
    let n = PayloadFixtures.interpret(PayloadFixtures.payload(title: "", body: ""))
    #expect(n.kind == .alert)
    #expect(n.title == nil)
    #expect(n.body == "")
    #expect(n.fallbacks.isEmpty)
  }

  @Test("Markup is kept as plain text")
  func markupIsPlain() {
    let n = PayloadFixtures.interpret(PayloadFixtures.payload(title: "<b>x</b> **y**"))
    #expect(n.title == "<b>x</b> **y**")
  }
}

@Suite("PayloadInterpreter decodes every format version")
struct PayloadVersionTests {
  @Test("v is decoded and only v != 1 is recorded", arguments: [1, 2, 0, -1])
  func version(_ v: Int) {
    let n = PayloadFixtures.interpret(PayloadFixtures.payload(v: v))
    #expect(n.kind == .alert)
    #expect(n.formatVersion == v)
    #expect(n.fallbacks.contains(.formatVersion) == (v != 1))
    #expect(n.decodeOutcome == (v == 1 ? .ok : .fallback))
    #expect(n.destination == .alert(fingerprint: "0000000000000001"))
  }
}
