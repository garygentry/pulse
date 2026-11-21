import Foundation
import PulseKit

/// The parsed transcript and the rules for what a new stream connection is sent.
///
/// A stream response is chunked: each write is one HTTP chunk, so `URLSession.bytes(for:)` delivers each event as it
/// is written. Ending a stream writes the zero-length terminator, a clean end of body.
struct SSEPlayback: Sendable {
  /// `retry: <ms>\n\n`, using the override when set.
  let retryBlock: Data
  /// Transcript blocks after the `retry` block, in order, each ending in a blank line.
  let blocks: [Data]
  /// The last `tick` block's id and data: the initial `TickState.current`.
  let initialTick: MockTick

  /// Parses the transcript: CRLF/CR normalised to LF, split on blank lines. A block with a `retry:` field is the retry
  /// block; blocks with `event: tick` carry `id:`/`data:`; comment blocks and other events are kept verbatim.
  /// - Throws: `FixtureCatalogError.indexUndecodable` when the transcript has no `retry` block or no tick.
  init(transcript: Data, retryOverride: Int?) throws(FixtureCatalogError) {
    let text = String(decoding: transcript, as: UTF8.self)
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
    var retry: Int?
    var blocks: [Data] = []
    var lastTick: MockTick?
    for raw in text.components(separatedBy: "\n\n") {
      let block = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\n"))
      guard !block.isEmpty else { continue }
      let lines = block.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
      if retry == nil, let line = lines.first(where: { Self.field("retry", of: $0) != nil }) {
        retry = Self.field("retry", of: line).flatMap { Int($0) }
        if retry == nil { throw .indexUndecodable(reason: "the SSE transcript's retry value is not an integer") }
        continue
      }
      if lines.contains(where: { Self.field("event", of: $0) == "tick" }) {
        guard let id = lines.lazy.compactMap({ Self.field("id", of: $0) }).first,
              let data = lines.lazy.compactMap({ Self.field("data", of: $0) }).first,
              let tick = MockTick(id: id, data: Data(data.utf8))
        else { throw .indexUndecodable(reason: "an SSE transcript tick has no usable id or data") }
        lastTick = tick
      }
      blocks.append(Data((block + "\n\n").utf8))
    }
    guard let retry else { throw .indexUndecodable(reason: "the SSE transcript has no retry block") }
    guard let lastTick else { throw .indexUndecodable(reason: "the SSE transcript has no tick") }
    self.retryBlock = Data("retry: \(retryOverride ?? retry)\n\n".utf8)
    self.blocks = blocks
    self.initialTick = lastTick
  }

  /// The value of `name:` on `line` (one leading space removed), or `nil` when the line is another field.
  private static func field(_ name: String, of line: String) -> String? {
    guard line.hasPrefix(name + ":") else { return nil }
    let value = line.dropFirst(name.count + 1)
    return String(value.hasPrefix(" ") ? value.dropFirst() : value)
  }

  /// Chunks sent right after the response headers. Every emitting prelude ends with a heartbeat, so a reconnect is
  /// heard from at once.
  func prelude(lastEventID: String?, ticks: TickState, condition: MockCondition) -> [Data] {
    switch condition.effective {
    case .silent: return []
    case .notReady: return [retryBlock, Self.heartbeat]
    default: break
    }
    if let lastEventID, lastEventID == ticks.current.id { return [retryBlock, Self.heartbeat] }
    if lastEventID == nil, ticks.emitted == 0 {
      var chunks = [retryBlock] + blocks
      if blocks.last != Self.heartbeat { chunks.append(Self.heartbeat) }
      return chunks
    }
    return [retryBlock, Self.block(for: ticks.current), Self.heartbeat]
  }

  /// `: heartbeat\n\n`.
  static let heartbeat = Data(": heartbeat\n\n".utf8)

  /// `id: <id>\nevent: tick\ndata: <json>\n\n`.
  static func block(for tick: MockTick) -> Data {
    var data = Data("id: \(tick.id)\nevent: tick\ndata: ".utf8)
    data.append(tick.data)
    data.append(Data("\n\n".utf8))
    return data
  }

  /// The response head of every stream.
  static let responseHead = Data(
    ("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-cache\r\n"
      + "Transfer-Encoding: chunked\r\nConnection: close\r\n\r\n").utf8)

  /// One HTTP chunk: `<hex length>\r\n<bytes>\r\n`.
  static func chunk(_ payload: Data) -> Data {
    var data = Data((String(payload.count, radix: 16) + "\r\n").utf8)
    data.append(payload)
    data.append(Data("\r\n".utf8))
    return data
  }

  /// The chunked-body terminator `0\r\n\r\n`.
  static let terminator = Data("0\r\n\r\n".utf8)

  /// The next tick, with fresh deterministic identities.
  ///
  /// `seq' = current.seq + 1`; `id' = "<generation>:<seq'>"`. For each identity key `k`: if `views == nil` or `k` is
  /// one of `views`' raw values, the value becomes `"sha256:" + hex64(k, seq')`, else it is unchanged. `hex64` is four
  /// FNV-1a 64 rounds over `"<generation>:<seq'>:<k>:<i>"` (`i = 0…3`) concatenated as 64 lower-case hex digits.
  /// `data'` is `template` with `identities` replaced and `observation.seq = seq'`, serialised on one line.
  static func next(after current: MockTick, template: Data, changing views: Set<ViewKind>?) -> MockTick {
    let generation = current.id.lastIndex(of: ":").map { String(current.id[..<$0]) } ?? current.id
    let seq = current.seq + 1
    let id = "\(generation):\(seq)"
    let changed = views.map { Set($0.map(\.rawValue)) }
    var identities = current.identities
    for key in identities.keys where changed == nil || changed!.contains(key) {
      identities[key] = "sha256:" + (0..<4).map { i in hex16(fnv1a64(Data("\(generation):\(seq):\(key):\(i)".utf8))) }
        .joined()
    }
    var object = (try? JSONSerialization.jsonObject(with: template)) as? [String: Any] ?? [:]
    object["identities"] = identities
    if var observation = object["observation"] as? [String: Any] {
      observation["seq"] = seq
      object["observation"] = observation
    }
    let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]))
      ?? Data()
    return MockTick(id: id, seq: seq, identities: identities, data: data)
  }
}

/// FNV-1a 64-bit hash (avoids a CryptoKit import; not a security function).
func fnv1a64(_ data: Data) -> UInt64 {
  var hash: UInt64 = 0xcbf2_9ce4_8422_2325
  for byte in data {
    hash ^= UInt64(byte)
    hash = hash &* 0x0000_0100_0000_01b3
  }
  return hash
}

/// 16 lower-case hex digits, zero-padded.
func hex16(_ value: UInt64) -> String {
  let digits = String(value, radix: 16)
  return String(repeating: "0", count: 16 - digits.count) + digits
}

extension MockTick {
  /// Builds a tick from its wire `id` and `data`; `nil` when the id has no numeric `seq` or the data has no
  /// `identities` object of strings.
  init?(id: String, data: Data) {
    guard let colon = id.lastIndex(of: ":"), let seq = Int(id[id.index(after: colon)...]),
          let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let identities = object["identities"] as? [String: String]
    else { return nil }
    self.init(id: id, seq: seq, identities: identities, data: data)
  }
}
