import Foundation
import Synchronization

/// One request as the stub saw it.
public struct RecordedRequest: Sendable, Hashable {
  public let url: URL
  public let method: String
  /// Header fields as set on the request, plus session `httpAdditionalHeaders` where URLSession merged them.
  public let headers: [String: String]
  public let timeoutInterval: TimeInterval
  /// The request body: `httpBody`, or the drained `httpBodyStream` (URLSession delivers bodies to a URLProtocol as a
  /// stream). `nil` when the request has none.
  public let body: Data?
}

/// Delivers a response piece by piece, under test control. Events sent before the request arrives are buffered.
public final class StubChannel: Sendable {
  enum Event: Sendable {
    case headers(status: Int, fields: [String: String])
    case body(Data)
    case finish
    case fail(URLError.Code)
  }
  private struct State { var loader: StubURLProtocol.Loader?; var buffered: [Event] = []; var stopped = false }
  private let state = Mutex(State())

  public init() {}

  /// Sends the status line and headers.
  public func sendHeaders(status: Int = 200, headers: [String: String] = [:]) { deliver(.headers(status: status, fields: headers)) }
  /// Sends a body chunk.
  public func send(_ data: Data) { deliver(.body(data)) }
  /// Sends a UTF-8 body chunk.
  public func send(_ text: String) { deliver(.body(Data(text.utf8))) }
  /// Ends the body cleanly.
  public func finish() { deliver(.finish) }
  /// Fails the request with `code`.
  public func fail(_ code: URLError.Code) { deliver(.fail(code)) }

  /// The request reached the stub.
  public var isAttached: Bool { state.withLock { $0.loader != nil } }
  /// URLSession called `stopLoading` (the task was cancelled or finished).
  public var isStopped: Bool { state.withLock { $0.stopped } }

  func attach(_ loader: StubURLProtocol.Loader) {
    let backlog = state.withLock { s -> [Event] in s.loader = loader; defer { s.buffered = [] }; return s.buffered }
    backlog.forEach(loader.deliver)
  }
  func markStopped() { state.withLock { $0.stopped = true; $0.loader = nil } }

  private func deliver(_ event: Event) {
    let loader = state.withLock { s -> StubURLProtocol.Loader? in
      guard !s.stopped else { return nil }
      if s.loader == nil { s.buffered.append(event) }
      return s.loader
    }
    loader?.deliver(event)
  }
}

/// A `URLProtocol` that answers requests to registered hosts from a per-host script.
///
/// `@unchecked Sendable`: `URLProtocol` is an Objective-C class. Each instance is driven by one URLSession loading
/// thread, and all shared state (the host registry, the scripts, the request logs) is in `Mutex`es.
public final class StubURLProtocol: URLProtocol, @unchecked Sendable {

  /// One scripted reply. Requests to a host consume steps in order.
  public enum Step: Sendable {
    /// A complete response.
    case respond(status: Int, headers: [String: String] = [:], body: Data = Data())
    /// Headers, then each chunk as a separate `didLoad`, then finish (or stay open when `finish == false`).
    case respondChunked(status: Int, headers: [String: String] = [:], chunks: [Data], finish: Bool = true)
    /// Fails with this `URLError` code (TLS codes, `.timedOut`, `.cannotConnectToHost`, …).
    case fail(URLError.Code)
    /// Never answers; ends only when the task is cancelled (`stopLoading`).
    case hang
    /// Answers through `channel`, under test control.
    case controlled(StubChannel)

    /// A JSON response with `Content-Type: application/json`.
    public static func json(_ status: Int = 200, _ body: Data, headers: [String: String] = [:]) -> Step {
      .respond(status: status, headers: headers.merging(["Content-Type": "application/json"]) { a, _ in a }, body: body)
    }
  }

  /// A registered host: its script and what it observed.
  public final class Host: Sendable {
    public let name: String
    /// `https://<name>`.
    public var baseURL: URL { URL(string: "https://\(name)")! }
    fileprivate struct State { var steps: [Step]; var requests: [RecordedRequest] = []; var stops = 0; var unscripted = 0 }
    fileprivate let state: Mutex<State>
    fileprivate init(name: String, steps: [Step]) { self.name = name; self.state = Mutex(State(steps: steps)) }

    /// Every request received, oldest first.
    public var requests: [RecordedRequest] { state.withLock { $0.requests } }
    /// How many times URLSession stopped a load for this host.
    public var stopLoadingCount: Int { state.withLock { $0.stops } }
    /// Requests that arrived after the script ran out (answered with `URLError(.resourceUnavailable)`).
    public var unscriptedRequestCount: Int { state.withLock { $0.unscripted } }
    /// Appends steps to the script.
    public func enqueue(_ steps: Step...) { state.withLock { $0.steps += steps } }

    fileprivate func take(_ request: RecordedRequest) -> Step? {
      state.withLock { s in
        s.requests.append(request)
        guard !s.steps.isEmpty else { s.unscripted += 1; return nil }
        return s.steps.removeFirst()
      }
    }
    fileprivate func noteStop() { state.withLock { $0.stops += 1 } }
  }

  /// The URLProtocol client callbacks for one load. `@unchecked Sendable` for the same reason as the class.
  ///
  /// URLSession expects client callbacks on the thread that called `startLoading`, from inside its run loop. Events
  /// raised there are delivered directly; events raised elsewhere (a `StubChannel` driven by the test) are performed
  /// on the loading thread's run loop, in the order they were raised.
  struct Loader: @unchecked Sendable {
    let proto: URLProtocol
    let client: any URLProtocolClient
    let url: URL
    let runLoop: RunLoop
    let modes: [RunLoop.Mode]

    /// Must be created inside `startLoading`, so it captures the loading thread's run loop.
    init(proto: URLProtocol, client: any URLProtocolClient, url: URL) {
      self.proto = proto
      self.client = client
      self.url = url
      self.runLoop = RunLoop.current
      let current = RunLoop.current.currentMode ?? .default
      self.modes = current == .default ? [.default] : [current, .default]
    }

    func deliver(_ event: StubChannel.Event) {
      if RunLoop.current === runLoop {
        deliverNow(event)
      } else {
        runLoop.perform(inModes: modes) { deliverNow(event) }
        CFRunLoopWakeUp(runLoop.getCFRunLoop())
      }
    }

    private func deliverNow(_ event: StubChannel.Event) {
      switch event {
      case .headers(let status, let fields):
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: fields)!
        client.urlProtocol(proto, didReceive: response, cacheStoragePolicy: .notAllowed)
      case .body(let data): client.urlProtocol(proto, didLoad: data)
      case .finish: client.urlProtocolDidFinishLoading(proto)
      case .fail(let code): client.urlProtocol(proto, didFailWithError: URLError(code))
      }
    }
  }

  private static let hosts = Mutex<[String: Host]>([:])
  private let channel = Mutex<StubChannel?>(nil)
  private let host = Mutex<Host?>(nil)

  // MARK: Registration

  /// `t-<uuid>.pulse.example.com`, unique per call.
  public static func uniqueHost() -> String { "t-\(UUID().uuidString.lowercased()).pulse.example.com" }

  /// Registers `steps` for `host` (replacing any earlier registration) and returns its handle.
  @discardableResult
  public static func register(host: String = uniqueHost(), _ steps: [Step]) -> Host {
    let h = Host(name: host, steps: steps)
    hosts.withLock { $0[host] = h }
    return h
  }

  /// Removes a host. Later requests to it are not intercepted.
  public static func unregister(_ host: Host) { hosts.withLock { $0[host.name] = nil } }

  /// Puts `StubURLProtocol` first in `configuration.protocolClasses`. Used as
  /// `EventStream.Dependencies.configureSession` and on `PulseClient.makeConfiguration()`.
  public static func install(into configuration: URLSessionConfiguration) {
    configuration.protocolClasses = [StubURLProtocol.self] + (configuration.protocolClasses ?? [])
  }

  /// A session whose requests to registered hosts are stubbed. Defaults to an ephemeral configuration.
  public static func makeSession(configuration: URLSessionConfiguration = .ephemeral) -> URLSession {
    let c = configuration.copy() as! URLSessionConfiguration
    install(into: c)
    return URLSession(configuration: c)
  }

  // MARK: URLProtocol

  public override class func canInit(with request: URLRequest) -> Bool {
    guard let name = request.url?.host() else { return false }
    return hosts.withLock { $0[name] != nil }
  }

  public override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  public override func startLoading() {
    guard let client, let url = request.url, let name = url.host(),
          let stub = Self.hosts.withLock({ $0[name] }) else {
      client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL)); return
    }
    host.withLock { $0 = stub }
    let record = RecordedRequest(url: url, method: request.httpMethod ?? "GET",
                                 headers: request.allHTTPHeaderFields ?? [:], timeoutInterval: request.timeoutInterval,
                                 body: request.httpBody ?? request.httpBodyStream.map(Self.drain))
    let loader = Loader(proto: self, client: client, url: url)
    switch stub.take(record) {
    case nil:
      loader.deliver(.fail(.resourceUnavailable))
    case .respond(let status, let headers, let body)?:
      loader.deliver(.headers(status: status, fields: headers))
      if !body.isEmpty { loader.deliver(.body(body)) }
      loader.deliver(.finish)
    case .respondChunked(let status, let headers, let chunks, let finish)?:
      loader.deliver(.headers(status: status, fields: headers))
      chunks.forEach { loader.deliver(.body($0)) }
      if finish { loader.deliver(.finish) }
    case .fail(let code)?:
      loader.deliver(.fail(code))
    case .hang?:
      break
    case .controlled(let c)?:
      channel.withLock { $0 = c }
      c.attach(loader)
    }
  }

  /// Reads the whole stream in 4 KiB chunks. Opens and closes the stream; a read error yields what was read so far.
  static func drain(_ stream: InputStream) -> Data {
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while true {
      let read = stream.read(&buffer, maxLength: buffer.count)
      if read <= 0 { break }
      data.append(buffer, count: read)
    }
    return data
  }

  public override func stopLoading() {
    host.withLock { $0 }?.noteStop()
    channel.withLock { $0 }?.markStopped()
  }
}
