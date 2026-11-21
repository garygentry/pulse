import Foundation
import Network
import Synchronization

/// Why a raw connection or read did not complete.
struct RawHTTPError: Error, CustomStringConvertible {
  let description: String
}

/// A raw `NWConnection` HTTP client for asserting the mock's exact bytes and headers, without URLSession or ATS in
/// the way. Every wait is bounded by a timeout; none sleeps for synchronisation.
final class RawHTTPClient: Sendable {
  /// A parsed response head.
  struct Head: Sendable {
    let status: Int
    /// Header names and values in wire order, names as sent.
    let fields: [(name: String, value: String)]
    /// The first value of a header, compared case-insensitively.
    func header(_ name: String) -> String? {
      fields.first { $0.name.lowercased() == name.lowercased() }?.value
    }
    /// Header names in wire order.
    var names: [String] { fields.map(\.name) }
  }

  /// A complete non-stream response.
  struct Response: Sendable {
    let head: Head
    let body: Data
    var status: Int { head.status }
    func header(_ name: String) -> String? { head.header(name) }
    var text: String { String(decoding: body, as: UTF8.self) }
  }

  private struct State {
    var data = Data()
    var eof = false
    var waiters: [CheckedContinuation<Bool?, Never>] = []
  }

  let connection: NWConnection
  private let state = Mutex(State())
  private let queue = DispatchQueue(label: "RawHTTPClient")

  private init(connection: NWConnection) {
    self.connection = connection
  }

  /// Connects to `127.0.0.1:port`. Throws when the connection is refused or not ready within `timeout`.
  static func connect(port: UInt16, timeout: Duration = .seconds(5)) async throws(RawHTTPError) -> RawHTTPClient {
    let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
    let client = RawHTTPClient(connection: connection)
    let failure: String? = await withCheckedContinuation { continuation in
      let fired = Mutex(false)
      let finish: @Sendable (String?) -> Void = { outcome in
        let first = fired.withLock { f in
          defer { f = true }
          return !f
        }
        if first { continuation.resume(returning: outcome) }
      }
      connection.stateUpdateHandler = { newState in
        switch newState {
        case .ready: finish(nil)
        case .waiting(let error), .failed(let error):
          connection.cancel()
          finish(String(describing: error))
        case .cancelled: finish("cancelled")
        default: break
        }
      }
      client.queue.asyncAfter(deadline: .now() + Double(timeout.components.seconds)) {
        connection.cancel()
        finish("not ready within \(timeout)")
      }
      connection.start(queue: client.queue)
    }
    if let failure { throw RawHTTPError(description: "connect to 127.0.0.1:\(port) failed: \(failure)") }
    client.receive()
    return client
  }

  private func receive() {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [self] data, _, isComplete, error in
      let finished = isComplete || error != nil
      let waiters = state.withLock { s in
        if let data { s.data.append(data) }
        if finished { s.eof = true }
        defer { s.waiters = [] }
        return s.waiters
      }
      for waiter in waiters { waiter.resume(returning: nil) }
      if !finished { receive() }
    }
  }

  /// Sends raw text.
  func send(_ text: String) {
    connection.send(content: Data(text.utf8), completion: .idempotent)
  }

  /// Sends a `GET` with `Host` and the given extra header lines.
  func get(_ target: String, headers: [String] = [], method: String = "GET") {
    let extra = headers.map { $0 + "\r\n" }.joined()
    send("\(method) \(target) HTTP/1.1\r\nHost: 127.0.0.1\r\n\(extra)\r\n")
  }

  func cancel() { connection.cancel() }

  /// Every byte received so far.
  var received: Data { state.withLock { $0.data } }
  /// Whether the server closed the connection.
  var isClosed: Bool { state.withLock { $0.eof } }

  /// Waits until `ready(received, closed)` holds or `timeout` passes; returns whether it held.
  @discardableResult
  func wait(timeout: Duration = .seconds(5), until ready: @escaping @Sendable (Data, Bool) -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    let kicker = Task { [self] in
      try? await Task.sleep(until: deadline)
      let waiters = state.withLock { s in
        defer { s.waiters = [] }
        return s.waiters
      }
      for waiter in waiters { waiter.resume(returning: nil) }
    }
    defer { kicker.cancel() }
    while true {
      let outcome: Bool? = await withCheckedContinuation { continuation in
        let decided = state.withLock { s -> Bool? in
          if ready(s.data, s.eof) { return true }
          if ContinuousClock.now >= deadline { return false }
          s.waiters.append(continuation)
          return nil
        }
        if let decided { continuation.resume(returning: decided) }
      }
      if let outcome { return outcome }
    }
  }

  /// Waits for the server to close the connection.
  func waitForClose(timeout: Duration = .seconds(5)) async -> Bool {
    await wait(timeout: timeout) { _, closed in closed }
  }

  /// Reads the response head at the start of the received bytes (this client reads one head per connection).
  func readHead(timeout: Duration = .seconds(5)) async throws(RawHTTPError) -> (Head, bodyStart: Int) {
    let ok = await wait(timeout: timeout) { data, _ in Self.headEnd(data) != nil }
    let data = received
    guard ok, let end = Self.headEnd(data) else {
      throw RawHTTPError(description: "no response head within \(timeout); got \(data.count) bytes")
    }
    let lines = String(decoding: data[..<end], as: UTF8.self).components(separatedBy: "\r\n").filter { !$0.isEmpty }
    let statusParts = lines.first?.split(separator: " ") ?? []
    guard statusParts.count >= 2, let status = Int(statusParts[1]) else {
      throw RawHTTPError(description: "bad status line: \(lines.first ?? "")")
    }
    let fields = lines.dropFirst().map { line -> (name: String, value: String) in
      let colon = line.firstIndex(of: ":") ?? line.endIndex
      let value = colon < line.endIndex ? line[line.index(after: colon)...] : ""
      return (String(line[..<colon]), value.trimmingCharacters(in: .whitespaces))
    }
    return (Head(status: status, fields: fields), end)
  }

  /// Reads one complete response (body by `Content-Length`; none for 304).
  func readResponse(timeout: Duration = .seconds(5)) async throws(RawHTTPError) -> Response {
    let (head, start) = try await readHead(timeout: timeout)
    let length = head.status == 304 ? 0 : Int(head.header("content-length") ?? "0") ?? 0
    let ok = await wait(timeout: timeout) { data, _ in data.count >= start + length }
    guard ok else { throw RawHTTPError(description: "body shorter than Content-Length \(length)") }
    let data = received
    return Response(head: head, body: Data(data[start..<(start + length)]))
  }

  /// The de-chunked stream body after the head, and whether the chunked terminator arrived.
  func streamBody() -> (payload: String, terminated: Bool) {
    let data = received
    guard let end = Self.headEnd(data) else { return ("", false) }
    let (payload, terminated) = Self.dechunk(Data(data[end...]))
    return (String(decoding: payload, as: UTF8.self), terminated)
  }

  /// Waits until the de-chunked stream body satisfies `ready`.
  @discardableResult
  func waitForStream(
    timeout: Duration = .seconds(5), until ready: @escaping @Sendable (String, Bool) -> Bool
  ) async -> Bool {
    await wait(timeout: timeout) { data, _ in
      guard let end = Self.headEnd(data) else { return false }
      let (payload, terminated) = Self.dechunk(Data(data[end...]))
      return ready(String(decoding: payload, as: UTF8.self), terminated)
    }
  }

  /// The index just past the first `\r\n\r\n`.
  static func headEnd(_ data: Data) -> Int? {
    data.firstRange(of: Data("\r\n\r\n".utf8)).map { $0.upperBound - data.startIndex }
  }

  /// Decodes complete HTTP chunks; stops at the first incomplete one.
  static func dechunk(_ data: Data) -> (Data, terminated: Bool) {
    let bytes = [UInt8](data)
    var payload = Data()
    var i = 0
    while true {
      guard let lineEnd = Self.find(Array("\r\n".utf8), in: bytes, from: i),
            let size = Int(String(decoding: bytes[i..<lineEnd], as: UTF8.self), radix: 16)
      else { return (payload, false) }
      let start = lineEnd + 2
      if size == 0 { return (payload, bytes.count >= start + 2) }
      guard bytes.count >= start + size + 2 else { return (payload, false) }
      payload.append(contentsOf: bytes[start..<(start + size)])
      i = start + size + 2
    }
  }

  /// The raw chunk sizes received after the head (for framing assertions).
  func chunkPayloads() -> [String] {
    let data = received
    guard let end = Self.headEnd(data) else { return [] }
    let bytes = [UInt8](data[end...])
    var chunks: [String] = []
    var i = 0
    while let lineEnd = Self.find(Array("\r\n".utf8), in: bytes, from: i),
          let size = Int(String(decoding: bytes[i..<lineEnd], as: UTF8.self), radix: 16), size > 0,
          bytes.count >= lineEnd + 2 + size + 2
    {
      chunks.append(String(decoding: bytes[(lineEnd + 2)..<(lineEnd + 2 + size)], as: UTF8.self))
      i = lineEnd + 2 + size + 2
    }
    return chunks
  }

  private static func find(_ needle: [UInt8], in bytes: [UInt8], from start: Int) -> Int? {
    guard bytes.count >= needle.count, start <= bytes.count - needle.count else { return nil }
    for i in start...(bytes.count - needle.count) where Array(bytes[i..<(i + needle.count)]) == needle {
      return i
    }
    return nil
  }
}
