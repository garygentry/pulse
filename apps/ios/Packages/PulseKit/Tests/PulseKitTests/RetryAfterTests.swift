import Foundation
import Testing
@testable import PulseKit

@Suite("Retry-After parsing")
struct RetryAfterTests {
  /// 2026-10-21 07:27:30 GMT.
  static let now: Date = {
    var c = DateComponents()
    (c.year, c.month, c.day, c.hour, c.minute, c.second) = (2026, 10, 21, 7, 27, 30)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "GMT")!
    return calendar.date(from: c)!
  }()

  struct Row: CustomStringConvertible, Sendable {
    let header: String?
    let expected: Duration?
    var description: String { header.map { "'\($0)'" } ?? "absent" }
  }

  static let rows: [Row] = [
    Row(header: "120", expected: .seconds(120)),
    Row(header: "0", expected: .zero),
    Row(header: " 30 ", expected: .seconds(30)),
    Row(header: "Wed, 21 Oct 2026 07:28:00 GMT", expected: .seconds(30)),
    Row(header: "Wednesday, 21-Oct-26 07:28:00 GMT", expected: .seconds(30)),
    Row(header: "Wed Oct 21 07:28:00 2026", expected: .seconds(30)),
    Row(header: "Wed, 21 Oct 2026 07:27:30 GMT", expected: .zero),
    Row(header: "Tue, 20 Oct 2026 07:28:00 GMT", expected: .zero),
    Row(header: "soon", expected: nil),
    Row(header: "-5", expected: nil),
    Row(header: "1.5", expected: nil),
    Row(header: "99999999999999999999", expected: nil),
    Row(header: "", expected: nil),
    Row(header: nil, expected: nil),
  ]

  @Test("Each Retry-After form yields the documented duration", arguments: rows)
  func parses(_ row: Row) {
    #expect(Classifier.parseRetryAfter(row.header, now: Self.now) == row.expected)
  }

  @Test("asctime with a space-padded single-digit day parses")
  func asctimePaddedDay() {
    let earlier = Self.now.addingTimeInterval(-20 * 86_400)   // 1 Oct 2026, 07:27:30
    #expect(Classifier.parseRetryAfter("Thu Oct  1 07:28:00 2026", now: earlier) == .seconds(30))
  }

  @Test("A fractional delta to an HTTP-date rounds up to the millisecond")
  func roundsUp() {
    let now = Self.now.addingTimeInterval(0.0004)
    #expect(Classifier.parseRetryAfter("Wed, 21 Oct 2026 07:28:00 GMT", now: now) == .milliseconds(30_000))
  }
}
