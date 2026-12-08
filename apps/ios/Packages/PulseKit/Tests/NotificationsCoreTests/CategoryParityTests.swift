import Foundation
import PulseKit
import Testing
@testable import NotificationsCore

@Suite("NotificationCategoryID parity with PushCategory")
struct CategoryParityTests {
  @Test("Each payload category maps to its identifier", arguments: [
    (nil as String?, nil as NotificationCategoryID?),
    ("PULSE_ALERT_FIRING", .alertFiring),
    ("PULSE_ALERT_RESOLVED", .alertResolved),
    ("PULSE_ALERT_SUMMARY", .alertSummary),
    ("PULSE_TEST", .test),
    ("future-value", nil),
  ])
  func mapping(_ raw: String?, _ expected: NotificationCategoryID?) {
    #expect(NotificationCategoryID(raw.map { OpenEnum<PushCategory>(rawValue: $0) }) == expected)
  }

  @Test("Raw values equal PushCategory's, in order")
  func rawValues() {
    #expect(NotificationCategoryID.allCases.map(\.rawValue) == PushCategory.allCases.map(\.rawValue))
    for category in PushCategory.allCases {
      #expect(NotificationCategoryID(.known(category))?.rawValue == category.rawValue)
    }
  }

  @Test("The initialiser is a hand-written switch, not init(rawValue:)")
  func noRawValueInit() throws {
    let source = try String(contentsOf: URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appending(path: "Sources/NotificationsCore/NotificationCategoryID.swift"), encoding: .utf8)
    let code = source.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
      .joined(separator: "\n")
    #expect(!code.contains("rawValue:"))
    #expect(code.contains("switch known"))
  }
}
