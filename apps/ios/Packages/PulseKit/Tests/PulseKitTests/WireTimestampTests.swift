import Foundation
import Testing
import PulseKit

@Suite struct WireTimestampTests {
  @Test("Whole-second ISO-8601 parses")
  func wholeSeconds() throws {
    let ts: WireTimestamp = "2026-11-20T10:15:30Z"
    let date = try #require(ts.date)
    #expect(date.timeIntervalSince1970 == 1_795_169_730)
  }

  @Test("Fractional seconds parse")
  func fractionalSeconds() throws {
    let ts: WireTimestamp = "2026-11-20T10:15:30.250Z"
    let date = try #require(ts.date)
    #expect(abs(date.timeIntervalSince1970 - 1_795_169_730.25) < 0.001)
  }

  @Test("A numeric UTC offset parses to the same instant")
  func offset() throws {
    let ts: WireTimestamp = "2026-11-20T12:15:30+02:00"
    #expect(try #require(ts.date).timeIntervalSince1970 == 1_795_169_730)
  }

  @Test("Unrecognised formats give nil rather than failing", arguments: [
    "", "yesterday", "2026-11-20", "1795688130", "2026-13-40T99:99:99Z",
  ])
  func unrecognised(_ raw: String) {
    #expect(WireTimestamp(raw).date == nil)
  }

  @Test("A timestamp field decodes as its string whatever the format")
  func decodingDoesNotParse() throws {
    struct Row: Decodable { let generatedAt: WireTimestamp }
    let row = try JSONDecoder().decode(Row.self, from: Data(#"{"generatedAt":"not a date"}"#.utf8))
    #expect(row.generatedAt == "not a date")
    #expect(row.generatedAt.date == nil)
  }

  @Test("A date formats as UTC with three fractional digits, truncated to the millisecond")
  func formatsDate() throws {
    #expect(WireTimestamp(Date(timeIntervalSince1970: 1_795_169_730)) == "2026-11-20T10:15:30.000Z")
    #expect(WireTimestamp(Date(timeIntervalSince1970: 1_795_169_730.2509)) == "2026-11-20T10:15:30.250Z")
    #expect(WireTimestamp(Date(timeIntervalSince1970: 1_795_169_730.0071)) == "2026-11-20T10:15:30.007Z")
    #expect(WireTimestamp(Date(timeIntervalSince1970: 1_795_169_730.9999)) == "2026-11-20T10:15:30.999Z")
    let round = try #require(WireTimestamp(Date(timeIntervalSince1970: 1_795_169_730.25)).date)
    #expect(abs(round.timeIntervalSince1970 - 1_795_169_730.25) < 0.001)
  }
}
