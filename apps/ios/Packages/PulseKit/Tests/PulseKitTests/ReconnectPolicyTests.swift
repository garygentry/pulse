import Foundation
import Testing
@testable import PulseKit

@Suite("Reconnect policy")
struct ReconnectPolicyTests {

  @Test("Defaults: 10 s floor, 60 s cap, attempt 0")
  func defaults() {
    let policy = ReconnectPolicy()
    #expect(policy.floor == .seconds(10))
    #expect(policy.cap == .seconds(60))
    #expect(policy.attempt == 0)
  }

  @Test("Attempt 0 waits exactly the server retry floor")
  func attemptZeroIsFloor() {
    for floor in [Duration.seconds(10), .seconds(3), .milliseconds(1500), .seconds(90)] {
      for seed in UInt64(1)...20 {
        var policy = ReconnectPolicy()
        policy.serverSuggested(floor)
        var random = SeededRandomSource(seed: seed)
        #expect(policy.nextDelay(using: &random) == floor)
      }
    }
  }

  @Test("Bounds with the default floor double to the 60 s cap")
  func boundsDefault() {
    let policy = ReconnectPolicy()
    let s = Duration.seconds
    #expect(policy.bounds(forAttempt: 0) == s(10)...s(10))
    #expect(policy.bounds(forAttempt: 1) == s(10)...s(20))
    #expect(policy.bounds(forAttempt: 2) == s(10)...s(40))
    #expect(policy.bounds(forAttempt: 3) == s(10)...s(60))
    #expect(policy.bounds(forAttempt: 4) == s(10)...s(60))
    #expect(policy.bounds(forAttempt: 1_000) == s(10)...s(60))
    #expect(policy.bounds(forAttempt: .max) == s(10)...s(60))
  }

  @Test("The cap is 60 s: no sample ever exceeds it")
  func capIsSixtySeconds() {
    var policy = ReconnectPolicy()
    var random = SeededRandomSource(seed: 99)
    for _ in 0..<500 { #expect(policy.nextDelay(using: &random) <= .seconds(60)) }
    #expect(policy.bounds(forAttempt: 50).upperBound == .seconds(60))
  }

  @Test("A floor above the cap wins for every attempt")
  func floorAboveCapWins() {
    var policy = ReconnectPolicy()
    policy.serverSuggested(.seconds(90))
    for n in [0, 1, 2, 3, 10, 1_000] { #expect(policy.bounds(forAttempt: n) == .seconds(90) ... .seconds(90)) }
    var random = SeededRandomSource(seed: 7)
    for _ in 0..<20 { #expect(policy.nextDelay(using: &random) == .seconds(90)) }
  }

  @Test("retry: 0 is raised to the 1 s minimum floor")
  func minimumFloor() {
    var policy = ReconnectPolicy()
    policy.serverSuggested(.zero)
    #expect(policy.floor == .seconds(1))
    #expect(ReconnectPolicy(floor: .milliseconds(5)).floor == .seconds(1))
    var random = SeededRandomSource(seed: 3)
    for _ in 0..<50 { #expect(policy.nextDelay(using: &random) >= .seconds(1)) }
  }

  @Test("serverSuggested does not change attempt")
  func suggestionKeepsAttempt() {
    var policy = ReconnectPolicy()
    var random = SeededRandomSource(seed: 1)
    _ = policy.nextDelay(using: &random)
    _ = policy.nextDelay(using: &random)
    policy.serverSuggested(.seconds(5))
    #expect(policy.attempt == 2)
    #expect(policy.floor == .seconds(5))
  }

  @Test("Seeds 1…50, attempts 0…8: 1 000 samples each are within bounds")
  func samplesWithinBounds() {
    let policy = ReconnectPolicy()
    for seed in UInt64(1)...50 {
      var random = SeededRandomSource(seed: seed)
      for n in 0...8 {
        let range = policy.bounds(forAttempt: n)
        for _ in 0..<1_000 {
          let sample = Self.sample(attempt: n, &random)
          guard range.contains(sample), sample >= policy.floor, sample <= max(policy.floor, policy.cap) else {
            Issue.record("seed \(seed) n \(n): \(sample) outside \(range)")
            return
          }
        }
      }
    }
  }

  @Test("Jitter: samples for n ≥ 1 vary and span at least 80 % of the range")
  func jitterSpan() {
    for n in 1...5 {
      var random = SeededRandomSource(seed: UInt64(n))
      let range = ReconnectPolicy().bounds(forAttempt: n)
      let samples = (0..<1_000).map { _ in Self.sample(attempt: n, &random) }
      #expect(Set(samples).count > 1)
      let span = samples.max()! - samples.min()!
      let width = range.upperBound - range.lowerBound
      #expect(span >= width * 0.8, "n=\(n) span \(span) of \(width)")
    }
  }

  @Test("nextDelay advances attempt; reset returns to an exact floor wait")
  func resetReturnsToFloor() {
    var policy = ReconnectPolicy()
    var random = SeededRandomSource(seed: 11)
    for expected in 1...4 {
      _ = policy.nextDelay(using: &random)
      #expect(policy.attempt == expected)
    }
    policy.reset()
    #expect(policy.attempt == 0)
    #expect(policy.nextDelay(using: &random) == policy.floor)
  }

  @Test("earliestReconnect is floor minus elapsed, clamped at zero")
  func earliestReconnect() {
    let policy = ReconnectPolicy()
    #expect(policy.earliestReconnect(elapsedSinceDisconnect: .zero) == .seconds(10))
    #expect(policy.earliestReconnect(elapsedSinceDisconnect: .seconds(3)) == .seconds(7))
    #expect(policy.earliestReconnect(elapsedSinceDisconnect: .seconds(10)) == .zero)
    #expect(policy.earliestReconnect(elapsedSinceDisconnect: .seconds(25)) == .zero)
  }

  @Test("The same seed gives the same delays")
  func deterministic() {
    func delays(_ seed: UInt64) -> [Duration] {
      var policy = ReconnectPolicy()
      var random = SeededRandomSource(seed: seed)
      return (0..<10).map { _ in policy.nextDelay(using: &random) }
    }
    #expect(delays(5) == delays(5))
    #expect(delays(5) != delays(6))
  }

  @Test("wholeNanoseconds truncates and saturates")
  func wholeNanoseconds() {
    #expect(Duration.seconds(2).wholeNanoseconds == 2_000_000_000)
    #expect(Duration.milliseconds(1500).wholeNanoseconds == 1_500_000_000)
    #expect(Duration(secondsComponent: Int64.max, attosecondsComponent: 0).wholeNanoseconds == .max)
    #expect(Duration(secondsComponent: Int64.min, attosecondsComponent: 0).wholeNanoseconds == .min)
    #expect(Duration.seconds(3).ms == 3_000)
  }

  /// A sample from attempt `n` of a fresh default policy.
  static func sample(attempt n: Int, _ random: inout SeededRandomSource) -> Duration {
    var policy = ReconnectPolicy()
    var throwaway = SeededRandomSource(seed: 0)
    for _ in 0..<n { _ = policy.nextDelay(using: &throwaway) }
    return policy.nextDelay(using: &random)
  }
}
