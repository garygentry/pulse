import Foundation

/// Incremental WHATWG `text/event-stream` parser over raw bytes.
/// Feed bytes in any chunking; outputs are identical for every split.
///
/// Works at the byte level on purpose: SSE dispatches an event on an empty line, so a line API that drops empty
/// lines cannot be used. CR, LF and CRLF line endings are all accepted. There is no size limit on a line or an event.
package struct SSEParser: Sendable {

  /// A dispatched event.
  package struct Event: Sendable, Equatable {
    /// The `event:` field, or `"message"` when the block had none.
    package let type: String
    /// The `data:` lines joined with LF, without the final LF. May be empty (`data:` with no value).
    package let data: String
    /// The last-event-ID buffer at dispatch: the most recent `id:` seen on this connection,
    /// even in an earlier block. `nil` when the buffer is empty.
    package let lastEventID: String?

    package init(type: String, data: String, lastEventID: String?) {
      self.type = type
      self.data = data
      self.lastEventID = lastEventID
    }
  }

  /// One parser result. A single byte completes at most one line, so it produces at most one output.
  package enum Output: Sendable, Equatable {
    /// A blank line dispatched an event with a non-empty data buffer.
    case event(Event)
    /// A line starting with `:`; the text after the colon, without one leading space.
    case comment(String)
    /// A valid `retry:` field (ASCII digits only, fitting in `Int64` milliseconds).
    case retry(Duration)
  }

  private static let bom: [UInt8] = [0xEF, 0xBB, 0xBF]
  private static let lf: UInt8 = 0x0A
  private static let cr: UInt8 = 0x0D
  private static let colon: UInt8 = 0x3A
  private static let space: UInt8 = 0x20

  private var bomPrefix: [UInt8] = []
  private var bomDone = false
  private var line: [UInt8] = []
  private var afterCR = false
  private var data: [UInt8] = []
  private var eventType: [UInt8] = []
  private var lastEventID: String?

  /// Creates a parser at the start of a stream (it will strip one leading UTF-8 BOM).
  package init() {}

  /// Consumes one byte. Returns the output that byte completes, if any.
  package mutating func push(_ byte: UInt8) -> Output? {
    guard bomDone else {
      if byte == Self.bom[bomPrefix.count] {
        bomPrefix.append(byte)
        if bomPrefix.count == Self.bom.count {
          bomPrefix = []
          bomDone = true
        }
        return nil
      }
      bomDone = true
      let replay = bomPrefix
      bomPrefix = []
      // Replayed BOM bytes are never line terminators, so only the current byte can produce an output.
      for b in replay { _ = consume(b) }
      return consume(byte)
    }
    return consume(byte)
  }

  /// Consumes a chunk. Returns its outputs in order. Equivalent to calling `push` per byte.
  package mutating func feed<Bytes: Sequence<UInt8>>(_ bytes: Bytes) -> [Output] {
    var outputs: [Output] = []
    for byte in bytes {
      if let output = push(byte) { outputs.append(output) }
    }
    return outputs
  }

  // MARK: Private

  private mutating func consume(_ byte: UInt8) -> Output? {
    if afterCR {
      afterCR = false
      if byte == Self.lf { return nil }  // second half of a CRLF
    }
    switch byte {
    case Self.cr:
      afterCR = true
      return endLine()
    case Self.lf:
      return endLine()
    default:
      line.append(byte)
      return nil
    }
  }

  private mutating func endLine() -> Output? {
    defer { line.removeAll(keepingCapacity: true) }
    if line.isEmpty { return dispatch() }
    if line[0] == Self.colon {
      return .comment(Self.text(Self.strippingOneSpace(line[1...])))
    }
    let name: ArraySlice<UInt8>
    let value: ArraySlice<UInt8>
    if let index = line.firstIndex(of: Self.colon) {
      name = line[..<index]
      value = Self.strippingOneSpace(line[(index + 1)...])
    } else {
      name = line[...]
      value = []
    }
    switch String(decoding: name, as: UTF8.self) {
    case "event":
      eventType = Array(value)
    case "data":
      data.append(contentsOf: value)
      data.append(Self.lf)
    case "id":
      if !value.contains(0x00) { lastEventID = value.isEmpty ? nil : Self.text(value) }
    case "retry":
      if let ms = Self.milliseconds(value) { return .retry(.milliseconds(ms)) }
    default:
      break
    }
    return nil
  }

  private mutating func dispatch() -> Output? {
    defer {
      data.removeAll(keepingCapacity: true)
      eventType.removeAll(keepingCapacity: true)
    }
    guard !data.isEmpty else { return nil }
    if data.last == Self.lf { data.removeLast() }
    let type = eventType.isEmpty ? "message" : Self.text(eventType[...])
    return .event(Event(type: type, data: Self.text(data[...]), lastEventID: lastEventID))
  }

  private static func strippingOneSpace(_ bytes: ArraySlice<UInt8>) -> ArraySlice<UInt8> {
    bytes.first == space ? bytes.dropFirst() : bytes
  }

  /// Non-empty, ASCII digits only, fits in `Int64`; otherwise `nil`.
  private static func milliseconds(_ bytes: ArraySlice<UInt8>) -> Int64? {
    guard !bytes.isEmpty else { return nil }
    var result: Int64 = 0
    for b in bytes {
      guard (0x30...0x39).contains(b) else { return nil }
      let (scaled, o1) = result.multipliedReportingOverflow(by: 10)
      let (sum, o2) = scaled.addingReportingOverflow(Int64(b - 0x30))
      guard !o1, !o2 else { return nil }
      result = sum
    }
    return result
  }

  private static func text(_ bytes: ArraySlice<UInt8>) -> String { String(decoding: bytes, as: UTF8.self) }
}
