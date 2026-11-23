import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("TargetKey")
struct TargetKeyTests {
  @Test("Host and service refs make keys") func hostService() throws {
    let host = try #require(TargetKey(TargetRef(id: "host:web01", kind: .known(.host))))
    #expect(host == TargetKey(kind: .host, id: "host:web01"))
    let service = try #require(TargetKey(TargetRef(id: "svc:web01/api", kind: .known(.service))))
    #expect(service.kind == .service)
    #expect(service.id == "svc:web01/api")
  }

  @Test("Endpoint and unknown kinds make no key") func noKey() {
    #expect(TargetKey(TargetRef(id: "ep:1", kind: .known(.endpoint))) == nil)
    #expect(TargetKey(TargetRef(id: "x", kind: OpenEnum(rawValue: "estate"))) == nil)
  }

  @Test("Description is kind:id") func description() {
    #expect(TargetKey(kind: .host, id: "host:web01").description == "host:host:web01")
    #expect(TargetKey(kind: .service, id: "svc:a").description == "service:svc:a")
  }
}
