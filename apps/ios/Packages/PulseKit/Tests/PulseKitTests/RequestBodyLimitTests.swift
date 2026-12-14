import Foundation
import Testing
import PulseTestSupport
@testable import PulseKit

@Suite("Per-operation request body limits")
struct RequestBodyLimitTests {
  static let key = IdempotencyKey(validating: String(repeating: "0", count: 32))!

  static func mutation(_ op: ContractOperation, bytes: Int) -> Endpoint {
    .mutation(op, body: Data(count: bytes), key: key, credential: TestCredential.a, timeout: .seconds(5))
  }

  @Test("A 16 385-byte mutation body throws 413 body-too-large and sends nothing",
        arguments: [ContractOperation.acknowledge, .removeAcknowledgement, .createSilence, .expireSilence])
  func overLimitMutation(_ op: ContractOperation) async throws {
    let stub = StubClient([.json(200, Data("{}".utf8))])
    let endpoint = Self.mutation(op, bytes: MutationLimits.bodyBytes + 1)
    #expect(endpoint.body?.count == 16_385)
    let client = stub.client
    await #expect(throws: PulseError.server(status: 413, code: .known(.invalidRequest), message: "",
                                            retryAfter: nil, reason: "body-too-large")) {
      try await PulseClient.$oversizedBodyHook.withValue({}) {
        _ = try await client.perform(endpoint, as: EmptyBody.self)
      }
    }
    #expect(stub.host.requests.isEmpty)
    #expect(stub.host.unscriptedRequestCount == 0)
  }

  @Test("A mutation body above the push bound but at the mutation bound is sent")
  func atLimitMutationSent() async throws {
    let stub = StubClient([.json(200, Data("{}".utf8))])
    _ = try await stub.client.perform(Self.mutation(.createSilence, bytes: MutationLimits.bodyBytes),
                                      as: EmptyBody.self)
    #expect(stub.host.requests.first?.body?.count == MutationLimits.bodyBytes)
  }

  @Test("A follow body over the push bound throws the push 413")
  func overLimitFollow() async throws {
    let stub = StubClient([.json(200, Data("{}".utf8))])
    let endpoint = Endpoint.follow(fingerprint: "0000000000000000", body: Data(count: PushLimits.requestBodyBytes + 1),
                                   credential: TestCredential.a)
    let client = stub.client
    await #expect(throws: PulseClient.oversizedBodyError) {
      try await PulseClient.$oversizedBodyHook.withValue({}) {
        _ = try await client.perform(endpoint, as: EmptyBody.self)
      }
    }
    #expect(stub.host.requests.isEmpty)
  }

  @Test("oversizedBodyError(for:) distinguishes mutations from every other operation",
        arguments: ContractOperation.allCases)
  func oversizedError(_ op: ContractOperation) {
    let expected: PulseError = op.isMutation
      ? .server(status: 413, code: .known(.invalidRequest), message: "", retryAfter: nil, reason: "body-too-large")
      : .server(status: 413, code: .known(.payloadTooLarge), message: "", retryAfter: nil)
    #expect(PulseClient.oversizedBodyError(for: op) == expected)
  }

  @Test("rejectInvalidInput synthesises 400 INVALID_REQUEST invalid-body")
  func invalidInput() async {
    let stub = StubClient([])
    let error = await stub.client.rejectInvalidInput(.acknowledge)
    #expect(error == .server(status: 400, code: .known(.invalidRequest), message: "", retryAfter: nil,
                             reason: "invalid-body"))
    #expect(stub.host.requests.isEmpty)
  }
}

private struct EmptyBody: Decodable, Sendable {}
