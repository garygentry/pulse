import Testing
import PulseKit

@Suite struct RandomSourceTests {
  private func first(_ n: Int, seed: UInt64) -> [UInt64] {
    var rng = SeededRandomSource(seed: seed)
    return (0..<n).map { _ in rng.next() }
  }

  @Test("Seed 42 produces the SplitMix64 reference values")
  func seed42Reference() {
    #expect(first(5, seed: 42) == [
      13_679_457_532_755_275_413, 2_949_826_092_126_892_291, 5_139_283_748_462_763_858,
      6_349_198_060_258_255_764, 701_532_786_141_963_250,
    ])
  }

  @Test("Seed 1234567 produces the published SplitMix64 test vector")
  func publishedVector() {
    #expect(first(5, seed: 1_234_567) == [
      6_457_827_717_110_365_317, 3_203_168_211_198_807_973, 9_817_491_932_198_370_423,
      4_593_380_528_125_082_431, 16_408_922_859_458_223_821,
    ])
  }

  @Test("Two instances with one seed produce equal sequences", arguments: [0, 1, 7, 42, UInt64.max])
  func sameSeedSameSequence(_ seed: UInt64) {
    var a = SeededRandomSource(seed: seed)
    var b = SeededRandomSource(seed: seed)
    #expect(a == b)
    for _ in 0..<100 { #expect(a.next() == b.next()) }
    #expect(a == b)
  }

  @Test("Different seeds diverge")
  func differentSeeds() {
    #expect(first(8, seed: 1) != first(8, seed: 2))
  }

  @Test("Standard library random APIs work through a random source")
  func stdlibInterop() {
    var rng = SeededRandomSource(seed: 3)
    for _ in 0..<1_000 {
      let v = Int64.random(in: 10...60, using: &rng)
      #expect((10...60).contains(v))
    }
    var system: any RandomSource = SystemRandomSource()
    var seen = Set<UInt64>()
    for _ in 0..<16 { seen.insert(system.next()) }
    #expect(seen.count > 1)
  }
}
