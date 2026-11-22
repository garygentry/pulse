import Foundation
import PulseKit
import PulseTestSupport
import Testing
@testable import Onboarding

@Suite("ScanDebouncer", .timeLimit(.minutes(1)))
struct ScanDebouncerTests {
  @Test("A repeat within the debounce is ignored; after it, and for a different payload, it is admitted")
  func debounce() {
    var debouncer = ScanDebouncer()
    let start = ContinuousClock.now
    let results = [
      debouncer.admit("a", now: start),
      debouncer.admit("a", now: start.advanced(by: .milliseconds(500))),
      debouncer.admit("a", now: start.advanced(by: Timing.scanDebounce - .milliseconds(1))),
      debouncer.admit("b", now: start.advanced(by: .milliseconds(600))),
      debouncer.admit("a", now: start.advanced(by: Timing.scanDebounce)),
    ]
    #expect(results == [true, false, false, true, true])
  }
}

@MainActor
@Suite("ScanModel", .timeLimit(.minutes(1)))
struct ScanModelTests {
  static let valid = "pulse://connect?v=1&url=https%3A%2F%2Fpulse.example.com"

  func settle(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<2_000 { if condition() { return true }; await Task.yield() }
    return condition()
  }

  @Test("A wrong-scheme code shows link.wrongScheme.scan, then a valid link is accepted and scanning stops")
  func rejectThenAccept() async {
    let clock = TestClock()
    let scanner = StubCodeScanner(payloads: ["https://pulse.example.com", Self.valid], clock: clock)
    final class Box { var accepted: [ConnectLink] = [] }
    let box = Box()
    let model = ScanModel(scanner: scanner) { box.accepted.append($0) }
    await model.resume()
    #expect(await clock.waitForSleepers(1))
    await clock.advance(by: .seconds(1))
    #expect(await settle { model.rejection != nil })
    #expect(model.rejection?.id == "link.wrongScheme.scan")
    #expect(box.accepted.isEmpty)
    #expect(await clock.waitForSleepers(1))
    await clock.advance(by: .seconds(1))
    #expect(await settle { !box.accepted.isEmpty })
    #expect(box.accepted.first?.baseURL == URL(string: "https://pulse.example.com")!)
    #expect(model.rejection == nil)
  }

  @Test("A held code reported at frame rate is handled once")
  func heldCodeOnce() {
    final class Box { var accepted = 0 }
    let box = Box()
    let model = ScanModel(scanner: StubCodeScanner(payloads: [])) { _ in box.accepted += 1 }
    for _ in 0..<30 { model.handle(.payload(Self.valid)) }
    #expect(box.accepted == 1)
  }

  @Test("Interruptions and failures update the state")
  func events() {
    let model = ScanModel(scanner: StubCodeScanner(payloads: [])) { _ in }
    model.handle(.interrupted)
    #expect(model.interrupted)
    model.handle(.resumed)
    #expect(!model.interrupted)
    model.handle(.failed)
    #expect(model.failed)
  }

  @Test("Permission states: denied does not start; requesting turns notDetermined into authorized")
  func permissions() async {
    let denied = StubCodeScanner(payloads: [], permission: .denied)
    let model = ScanModel(scanner: denied) { _ in }
    await model.resume()
    #expect(model.permission == .denied)
    #expect(!model.failed)

    let unknown = ScanModel(scanner: StubCodeScanner(payloads: [], permission: .notDetermined)) { _ in }
    #expect(unknown.permission == .notDetermined)
    await unknown.requestAccess()
    #expect(unknown.permission == .authorized)
  }

  @Test("The stub refuses to start without permission")
  func stubNotAuthorized() async {
    let scanner = StubCodeScanner(payloads: [], permission: .restricted)
    await #expect(throws: ScannerError.notAuthorized(.restricted)) {
      try await scanner.start { _ in }
    }
  }

  @Test("Every camera permission raw value round-trips; only authorized can scan")
  func cameraPermission() {
    for permission in CameraPermission.allCases {
      #expect(CameraPermission(rawValue: permission.rawValue) == permission)
      #expect(permission.canScan == (permission == .authorized))
    }
  }
}
