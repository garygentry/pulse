import Foundation
import PulseKit
import Testing
@testable import ConnectionStore

/// The device credential on the active server's handshake.
@MainActor
@Suite("Handshake credential", .timeLimit(.minutes(1)))
struct HandshakeCredentialTests {
  @Test("the provider is asked exactly once per handshake, only for the active server")
  func oncePerHandshakeForConnectedID() async throws {
    let provider = StubCredentialProvider()
    let h = StoreHarness(servers: [1, 2])
    h.store.setHandshakeCredentialProvider(provider)
    await h.launch()
    #expect(await h.waitLive(1))
    let a = try #require(h.id(1))
    let b = try #require(h.id(2))
    #expect(provider.requests == [a])
    #expect(h.ledger.sentCredentials.values.map(\.url) == [RegistryFixtures.url(1)])
    #expect(h.ledger.sentCredentials.values.map(\.credential) == [StubCredentialProvider.raw])

    await h.store.switchTo(b)
    #expect(await h.waitLive(2))
    #expect(provider.requests == [a, b])
    let handshakes = h.ledger.count { if case .handshake = $0 { true } else { false } }
    #expect(handshakes == provider.requests.count)
    #expect(h.ledger.sentCredentials.values.map(\.url) == [RegistryFixtures.url(1), RegistryFixtures.url(2)])
  }

  @Test("a provider returning nil for a server sends no credential there")
  func providerNilSendsNil() async throws {
    let h = StoreHarness(servers: [1, 2])
    let provider = StubCredentialProvider()
    h.store.setHandshakeCredentialProvider(provider)
    await h.launch()
    #expect(await h.waitLive(1))
    let a = try #require(h.id(1))
    let b = try #require(h.id(2))
    provider.only = [a]
    await h.store.switchTo(b)
    #expect(await h.waitLive(2))
    #expect(h.ledger.sentCredentials.values.map(\.credential) == [StubCredentialProvider.raw, nil])
  }

  @Test("no provider sends no credential")
  func nilProviderSendsNil() async {
    let h = StoreHarness(servers: [1])
    await h.launch()
    #expect(await h.waitLive(1))
    #expect(h.ledger.sentCredentials.values.map(\.credential) == [nil])
  }

  @Test("clearing the provider stops sending the credential")
  func clearedProvider() async throws {
    let h = StoreHarness(servers: [1, 2])
    h.store.setHandshakeCredentialProvider(StubCredentialProvider())
    await h.launch()
    #expect(await h.waitLive(1))
    h.store.setHandshakeCredentialProvider(nil)
    let b = try #require(h.id(2))
    await h.store.switchTo(b)
    #expect(await h.waitLive(2))
    #expect(h.ledger.sentCredentials.values.map(\.credential) == [StubCredentialProvider.raw, nil])
  }

  @Test("the persisted record never contains the credential")
  func encodedRecordsHaveNoCredential() async throws {
    let h = StoreHarness(servers: [1], scripts: [1: .init(handshake: .compatible(capabilities: ["push", "writes"]))])
    h.store.setHandshakeCredentialProvider(StubCredentialProvider())
    await h.launch()
    #expect(await h.waitLive(1))
    #expect(await h.settle {
      (try? RegistryFixtures.persisted(h.secure))?.servers.first?.lastHandshake?.device != nil
    })
    let persisted = try #require(try RegistryFixtures.persisted(h.secure))
    #expect(persisted.servers.first?.lastHandshake?.device?.denial == "credential-not-received")
    for bytes in h.secure.snapshot().values {
      let text = String(decoding: bytes, as: UTF8.self)
      #expect(!text.contains(StubCredentialProvider.raw))
      #expect(!text.contains("X-Pulse-Device"))
    }
    let id = try #require(h.id(1))
    let memory = try #require(h.store.server(id)?.lastHandshake)
    let encoded = String(decoding: try JSONEncoder().encode(memory), as: UTF8.self)
    #expect(!encoded.contains(StubCredentialProvider.raw))
  }
}
