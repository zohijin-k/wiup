import Foundation
import Testing

@testable import WiupCore

struct RetryHistoryTests {
  let now = Date(timeIntervalSince1970: 2_000_000)
  let key = ReconnectGrant(name: "Studio", accessPoint: "02:03:04:05:06:07")!
  func sample(
    _ hoursAgo: Double, _ outcome: Impact.FollowUp = .noGain,
    _ origin: Impact.Origin = .reconnect, track: inout RetryHistory
  ) -> Impact {
    var t = ImpactTracker()
    let time = now.addingTimeInterval(-3600 * hoursAgo)
    let rules = Priority().rules(mode: .automatic, wifi: "Home", hotspot: key.name)
    var receipt =
      origin == .reconnect
      ? t.reconnected(at: time, grant: key, outcome: .changed)!
      : t.switched(
        at: time, rules: rules, outcome: .changed, manual: origin == .manual,
        backup: origin == .backup)!
    receipt.record(.pending)
    track.track(receipt)
    for i in 0...2 {
      let reading = Sample(
        time: time.addingTimeInterval(Double(i) * 30), dbm: -60, local: 5, remote: 20,
        quality: Quality(
          echoes: EchoSeries("5 packets transmitted, 5 packets received, 0% packet loss"),
          lookupMS: 2))
      receipt = t.observe(Link(origin == .reconnect ? key.name : rules.target, reading))!
    }
    receipt.record(outcome)
    return receipt
  }
  @Test func twoIndependentResultsRequired() {
    var h = RetryHistory()
    let a = sample(3, track: &h)
    let b = sample(1, track: &h)
    #expect(h.adjustment(for: .reconnect, in: [a, a], at: now) == nil)
    #expect(h.adjustment(for: .reconnect, in: [b], at: now) == nil)
    #expect(
      h.adjustment(for: .reconnect, in: [a, b], at: now) == now.addingTimeInterval(23 * 3600))
    #expect(
      h.adjustment(for: .reconnect, in: [a, b], at: now.addingTimeInterval(23 * 3600)) == nil)
    #expect(RetryHistory().adjustment(for: .reconnect, in: [a, b], at: now) == nil)
  }
  @Test func skipIncompleteAndStopAtSustained() {
    var h = RetryHistory()
    var rows = [
      sample(10, track: &h), sample(6, .interrupted, track: &h), sample(4, .pending, track: &h),
    ]
    #expect(h.adjustment(for: .reconnect, in: rows, at: now) == nil)
    rows.append(sample(3, track: &h))
    #expect(h.adjustment(for: .reconnect, in: rows, at: now) != nil)
    rows.append(sample(2, .sustained, track: &h))
    rows.append(sample(1, track: &h))
    #expect(h.adjustment(for: .reconnect, in: rows, at: now) == nil)
  }
  @Test func neverBorrowEvidenceAcrossActionsOrAuthorizations() throws {
    var h = RetryHistory()
    var unrelated = RetryHistory()
    var rows = [
      sample(30, .noGain, .automatic, track: &h), sample(3, track: &h),
      sample(2, .noGain, .automatic, track: &unrelated), sample(2, .noGain, .backup, track: &h),
      sample(1, .noGain, .manual, track: &h),
    ]
    for origin: Impact.Origin in [.automatic, .manual, .backup, .reconnect, .unassisted] {
      #expect(h.adjustment(for: origin, in: rows, at: now) == nil)
    }
    rows.append(sample(1, .noGain, .automatic, track: &h))
    let copy = try JSONDecoder().decode(RetryHistory.self, from: JSONEncoder().encode(h))
    #expect(
      copy.adjustment(for: .automatic, in: rows, at: now) == now.addingTimeInterval(71 * 3600))
    #expect(
      copy.adjustment(for: .automatic, in: rows, at: now.addingTimeInterval(71 * 3600)) == nil)
    #expect(!String(decoding: try JSONEncoder().encode(h), as: UTF8.self).contains(key.name))
  }
  @Test func neverInferFromMissingFutureOrExpiredEvidence() {
    var h = RetryHistory()
    let rows = [sample(168, track: &h), sample(-1, track: &h), sample(1, track: &h)]
    #expect(h.adjustment(for: .reconnect, in: rows, at: now) == nil)
    let b = sample(167, track: &h)
    #expect(h.adjustment(for: .reconnect, in: rows + [b], at: now) == now.addingTimeInterval(3600))
  }
}
