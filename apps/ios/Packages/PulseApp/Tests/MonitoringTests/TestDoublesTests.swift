import ConnectionStore
import Foundation
import PulseKit
import Testing
@testable import Monitoring

@MainActor
@Suite("Test doubles")
struct TestDoublesTests {
  @Test("Scripted results are returned in order and calls are recorded")
  func scriptOrder() async throws {
    let reader = StubReader(baseURL: Fixtures.a.baseURL)
    let payload = try TestPayloads.timeline()
    await reader.script("timeline", [.success(payload), .failure(.timeout)])
    await reader.script("alertHistory:24h", [.failure(.notReady)])

    let first = await capture { try await reader.timeline() }
    let second = await capture { try await reader.timeline() }
    let third = await capture { try await reader.alertHistory(range: .h24) }
    #expect(try first.get() == payload)
    #expect(second.error == .timeout)
    #expect(third.error == .notReady)
    let calls = await reader.calls
    #expect(calls == ["timeline", "timeline", "alertHistory:24h"])
  }

  @Test("Op names carry query, endpoint and range")
  func opNames() async {
    let reader = StubReader(baseURL: Fixtures.a.baseURL)
    await reader.script("targetHistory:host.cpu.utilization:none", [.failure(.timeout)])
    await reader.script("checkHistory:endpoint:web01/https:1h", [.failure(.timeout)])
    await reader.script("estateHistory:engine.active-series:7d", [.failure(.timeout)])
    await reader.script("alertHistory:none", [.failure(.timeout)])
    _ = try? await reader.targetHistory(drilldownID: "host:web01", query: .known(.hostCPUUtilization), range: nil)
    _ = try? await reader.checkHistory(endpoint: "endpoint:web01/https", range: .h1)
    _ = try? await reader.estateHistory(.known(.engineActiveSeries), range: .d7)
    _ = try? await reader.alertHistory(range: nil)
    let calls = await reader.calls
    #expect(calls == ["targetHistory:host.cpu.utilization:none", "checkHistory:endpoint:web01/https:1h",
                      "estateHistory:engine.active-series:7d", "alertHistory:none"])
  }

  @Test("A held call waits for release")
  func holdRelease() async throws {
    let reader = StubReader(baseURL: Fixtures.a.baseURL)
    let payload = try TestPayloads.timeline()
    await reader.script("timeline", [.success(payload)])
    await reader.hold("timeline")
    let task = Task { () async -> Result<TimelinePayload, PulseError> in
      do { return .success(try await reader.timeline()) } catch let error as PulseError { return .failure(error) }
      catch { return .failure(.cancelled) }
    }
    let waiting = await settle { await reader.waitingCount("timeline") == 1 }
    #expect(waiting)
    await reader.release("timeline")
    let result = await task.value
    #expect(try result.get() == payload)
  }

  @Test("Cancelling a held call resumes it with .cancelled")
  func cancelResumesCancelled() async throws {
    let reader = StubReader(baseURL: Fixtures.a.baseURL)
    await reader.script("timeline", [.success(try TestPayloads.timeline())])
    await reader.hold("timeline")
    let task = Task { () async -> Result<TimelinePayload, PulseError> in
      do { return .success(try await reader.timeline()) } catch let error as PulseError { return .failure(error) }
      catch { return .failure(.timeout) }
    }
    _ = await settle { await reader.calls.count == 1 }
    task.cancel()
    let result = await task.value
    #expect(result.error == .cancelled)
    #expect(await reader.waitingCount("timeline") == 0)
  }

  @Test("FakeStoreContext yields to every subscriber and drops cancelled ones")
  func subscribers() async {
    let context = FakeStoreContext(active: Fixtures.a)
    let first = context.identityChanged(.overview)
    let second = context.identityChanged(.overview)
    #expect(context.subscriberCount(.overview) == 2)
    #expect(context.subscriberCount(.alerts) == 0)

    let counter = Counter()
    let consumers = [first, second].map { stream in
      Task { for await _ in stream { counter.count += 1 } }
    }
    context.yield(.overview)
    let delivered = await settle { counter.count == 2 }
    #expect(delivered)

    consumers[0].cancel()
    let dropped = await settle { context.subscriberCount(.overview) == 1 }
    #expect(dropped)
    consumers[1].cancel()
    let empty = await settle { context.subscriberCount(.overview) == 0 }
    #expect(empty)
  }

  @Test("FakeStoreContext records reports and failure entries")
  func recordsFailures() {
    let context = FakeStoreContext(active: Fixtures.a)
    let entry = ReadFailureLog.Entry(source: .view(.alerts), screen: "alerts.firing", error: .timeout,
                                     at: Date(timeIntervalSince1970: 1_795_132_800))
    context.reportReadFailure(.timeout, view: .alerts, server: Fixtures.aID)
    context.recordReadFailure(entry, server: Fixtures.aID)
    #expect(context.reports.count == 1)
    #expect(context.reports.first?.1 == .alerts)
    #expect(context.recorded == [entry])
  }
}

@MainActor
private final class Counter {
  var count = 0
}

/// Runs `body`, converting its thrown error to a `Result`.
private func capture<T>(isolation: isolated (any Actor)? = #isolation,
                        _ body: () async throws -> T) async -> Result<T, PulseError> {
  do { return .success(try await body()) } catch let error as PulseError { return .failure(error) } catch {
    return .failure(.unreachable(.noRoute))
  }
}

private extension Result {
  var error: Failure? {
    if case .failure(let error) = self { return error }
    return nil
  }
}
