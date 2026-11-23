import Testing
@testable import Monitoring

@Suite("RequestSequencer")
struct RequestSequencerTests {
  @Test("Tokens are monotonic and start after zero")
  func monotonicTokens() {
    var sequencer = RequestSequencer()
    #expect(sequencer.lastIssued == 0)
    let first = sequencer.issue()
    let second = sequencer.issue()
    let third = sequencer.issue()
    #expect(first.raw == 1)
    #expect(first < second)
    #expect(second < third)
    #expect(sequencer.lastIssued == 3)
  }

  @Test("isNewer before and after an apply")
  func isNewerAroundApply() {
    var sequencer = RequestSequencer()
    let older = sequencer.issue()
    let newer = sequencer.issue()
    #expect(sequencer.isNewer(older))
    #expect(sequencer.isNewer(newer))
    sequencer.markApplied(newer)
    #expect(sequencer.lastApplied == newer)
    #expect(!sequencer.isNewer(older))
    #expect(!sequencer.isNewer(newer))
    let latest = sequencer.issue()
    #expect(sequencer.isNewer(latest))
  }

  @Test("A failure does not advance lastApplied, so an older success still applies")
  func failuresDoNotAdvance() {
    var sequencer = RequestSequencer()
    let first = sequencer.issue()
    sequencer.markApplied(first)
    let older = sequencer.issue()
    let newer = sequencer.issue()
    // `newer` fails: nothing is marked.
    #expect(sequencer.lastApplied == first)
    #expect(sequencer.isNewer(older))
    sequencer.markApplied(older)
    #expect(sequencer.isNewer(newer))
  }

  @Test("isLatestIssued is true only for the last token")
  func latestIssued() {
    var sequencer = RequestSequencer()
    let first = sequencer.issue()
    #expect(sequencer.isLatestIssued(first))
    let second = sequencer.issue()
    #expect(!sequencer.isLatestIssued(first))
    #expect(sequencer.isLatestIssued(second))
  }
}
