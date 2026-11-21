import Foundation
import PulseTestSupport
@testable import PulseKit

/// A `PulseClient` whose session is `PulseClient.makeConfiguration()` plus `StubURLProtocol`, on a unique host.
struct StubClient {
  let client: PulseClient
  let host: StubURLProtocol.Host

  init(_ steps: [StubURLProtocol.Step], path: String = "", transport: TransportPolicy = .httpsOnly,
       scheme: String = "https") {
    host = StubURLProtocol.register(steps)
    let configuration = PulseClient.makeConfiguration()
    StubURLProtocol.install(into: configuration)
    client = PulseClient(baseURL: URL(string: "\(scheme)://\(host.name)\(path)")!, transport: transport,
                         session: URLSession(configuration: configuration))
  }

  /// A JSON 200 step with the body of a committed fixture.
  static func fixture(_ relativePath: String, headers: [String: String] = [:]) throws -> StubURLProtocol.Step {
    .json(200, try ContractFixtures.data(relativePath), headers: headers)
  }
}

extension RecordedRequest {
  /// A header value by case-insensitive name.
  func header(_ name: String) -> String? {
    headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
  }
}

/// Polls `condition` every 10 ms for at most `limit`. Returns whether it became true.
func eventually(within limit: Duration = .seconds(5), _ condition: @Sendable () -> Bool) async -> Bool {
  let clock = ContinuousClock()
  let deadline = clock.now + limit
  while clock.now < deadline {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(10))
  }
  return condition()
}
