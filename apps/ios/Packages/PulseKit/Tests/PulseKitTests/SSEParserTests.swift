import Foundation
import Testing
@testable import PulseKit

@Suite("SSE parser")
struct SSEParserTests {
  typealias Output = SSEParser.Output

  static func parse(_ text: String) -> [Output] { parse(Array(text.utf8)) }
  static func parse(_ bytes: [UInt8]) -> [Output] {
    var parser = SSEParser()
    return parser.feed(bytes)
  }
  static func event(_ data: String, type: String = "message", id: String? = nil) -> Output {
    .event(SSEParser.Event(type: type, data: data, lastEventID: id))
  }

  static let sample = "retry: 10000\n\nid: g:1\nevent: tick\ndata: {\"a\":1}\n\n: heartbeat\n\ndata: x\n\n"

  @Test("LF, CR and CRLF endings produce identical outputs")
  func lineEndings() {
    let lf = Self.parse(Self.sample)
    #expect(lf.count == 4)
    #expect(Self.parse(Self.sample.replacingOccurrences(of: "\n", with: "\r\n")) == lf)
    #expect(Self.parse(Self.sample.replacingOccurrences(of: "\n", with: "\r")) == lf)
  }

  @Test("A CRLF split across two feeds is one line ending")
  func crlfAcrossChunks() {
    var parser = SSEParser()
    var outputs = parser.feed(Array("data: a\r".utf8))
    outputs += parser.feed(Array("\n\r".utf8))
    outputs += parser.feed(Array("\n".utf8))
    #expect(outputs == [Self.event("a")])
  }

  @Test("Every byte-level split gives the same outputs as one feed")
  func byteAtATime() {
    let whole = Self.parse(Self.sample)
    var parser = SSEParser()
    var outputs: [Output] = []
    for byte in Self.sample.utf8 { if let o = parser.push(byte) { outputs.append(o) } }
    #expect(outputs == whole)
  }

  @Test("Multi-line data is joined with LF; empty data dispatches an empty string")
  func multiLineData() {
    #expect(Self.parse("data: a\ndata: b\n\n") == [Self.event("a\nb")])
    #expect(Self.parse("data:\n\n") == [Self.event("")])
  }

  @Test("Comments: one leading space stripped; a bare colon is empty")
  func comments() {
    #expect(Self.parse(": heartbeat\n") == [.comment("heartbeat")])
    #expect(Self.parse(":\n") == [.comment("")])
    #expect(Self.parse(":  two\n") == [.comment(" two")])
  }

  @Test("retry: digits only, fitting Int64")
  func retry() {
    #expect(Self.parse("retry: 10000\n") == [.retry(.milliseconds(10000))])
    #expect(Self.parse("retry:0\n") == [.retry(.zero)])
    #expect(Self.parse("retry: 10s\n").isEmpty)
    #expect(Self.parse("retry:\n").isEmpty)
    #expect(Self.parse("retry: -1\n").isEmpty)
    #expect(Self.parse("retry: 99999999999999999999\n").isEmpty)
    #expect(Self.parse("retry: 1 0\n").isEmpty)
  }

  @Test("id persists across blocks; NUL ignored; empty resets")
  func lastEventID() {
    #expect(Self.parse("id: 1\ndata: a\n\ndata: b\n\n") == [Self.event("a", id: "1"), Self.event("b", id: "1")])
    #expect(Self.parse(Array("id: 1\n\nid: 2".utf8) + [0x00] + Array("\ndata: a\n\n".utf8))
            == [Self.event("a", id: "1")])
    #expect(Self.parse("id: 1\n\nid:\ndata: a\n\n") == [Self.event("a", id: nil)])
  }

  @Test("A block with only id or event dispatches nothing; no event field means message")
  func emptyBlocks() {
    #expect(Self.parse("id: 1\n\n").isEmpty)
    #expect(Self.parse("event: tick\n\n").isEmpty)
    #expect(Self.parse("event: tick\n\ndata: a\n\n") == [Self.event("a")])  // event type cleared at dispatch
    #expect(Self.parse("event: tick\ndata: a\n\n") == [Self.event("a", type: "tick")])
  }

  @Test("Only one leading BOM is stripped, even split across chunks; a later BOM is data")
  func bom() {
    let bom: [UInt8] = [0xEF, 0xBB, 0xBF]
    #expect(Self.parse(bom + Array("data: a\n\n".utf8)) == [Self.event("a")])
    // A second BOM makes the field name unknown, so the block dispatches nothing.
    #expect(Self.parse(bom + bom + Array("data: a\n\n".utf8)).isEmpty)
    var parser = SSEParser()
    var outputs = parser.feed([0xEF])
    outputs += parser.feed([0xBB])
    outputs += parser.feed(Array([0xBF] + Array("data: a\n\n".utf8)))
    #expect(outputs == [Self.event("a")])
    #expect(Self.parse("data: \u{FEFF}x\n\n") == [Self.event("\u{FEFF}x")])
  }

  @Test("A partial BOM is replayed as line bytes")
  func partialBOM() {
    // EF BB then LF: the replayed bytes form a (junk) line, and the LF still ends it.
    #expect(Self.parse([0xEF, 0xBB, 0x0A] + Array("data: a\n\n".utf8)) == [Self.event("a")])
    // EF then a field: the replayed byte stays on the line, so the name is not `data`.
    #expect(Self.parse([0xEF] + Array("data: a\n\n".utf8)).isEmpty)
    // EF then ':' keeps EF as part of the line: not a comment.
    #expect(Self.parse([0xEF] + Array(":x\n".utf8)).isEmpty)
  }

  @Test("A field with no colon has an empty value; only one space after the colon is stripped")
  func fieldParsing() {
    #expect(Self.parse("data\n\n") == [Self.event("")])
    #expect(Self.parse("data:  x\n\n") == [Self.event(" x")])
    #expect(Self.parse("unknown: x\ndata: y\n\n") == [Self.event("y")])
  }

  @Test("An unterminated final block is not dispatched")
  func unterminated() {
    #expect(Self.parse("data: a\n").isEmpty)
    #expect(Self.parse("data: a").isEmpty)
  }

  @Test("Invalid UTF-8 decodes with replacement characters")
  func invalidUTF8() {
    #expect(Self.parse(Array("data: ".utf8) + [0xFF] + Array("\n\n".utf8)) == [Self.event("\u{FFFD}")])
  }
}
