import Foundation
import Testing

@testable import WiupCore

private func echoes(_ delays: [Int?]) -> EchoSeries? {
  let rows = delays.enumerated().compactMap { i, d in
    d.map { "64 bytes from 1.1.1.1: icmp_seq=\(i) ttl=52 time=\($0).00 ms" }
  }
  return EchoSeries(
    rows.joined(separator: "\n")
      + "\n5 packets transmitted, \(rows.count) packets received, 0.0% packet loss")
}
private func point(_ second: Int, _ ms: Double?, _ name: String? = "A", tcp: Bool = false) -> Link {
  let series = echoes(ms == nil ? [] : [3, 6, 9, 12, 15])
  return Link(
    name,
    Sample(
      time: Date(timeIntervalSince1970: Double(second)), dbm: -71, local: 6, remote: ms,
      quality: Quality(echoes: series, lookupMS: ms, tcpReached: tcp)))
}
private func pair() -> Rules {
  var rules = Rules()
  rules.source = "A"
  rules.target = "B"
  rules.mode = .automatic
  return rules
}
private func preflight(_ latency: Double?) -> ImpactTracker {
  var state = ImpactTracker()
  for t in [0, 30, 60] { _ = state.observe(point(t, latency)) }
  return state
}
private func change(
  _ state: inout ImpactTracker, _ outcome: Outcome = .changed, manual: Bool = false
) -> Impact? {
  state.switched(
    at: Date(timeIntervalSince1970: 64), rules: pair(), outcome: outcome, manual: manual)
}

@Test func pingSeriesSupportsTotalLossMissingPacketsAndJitter() {
  let series = echoes([8, 11, nil, 30, 35])
  #expect(series?.loss == 20 && series?.jitter == 4 && series?.pairs == 2)
  #expect(echoes([])?.loss == 100)
  #expect(echoes([nil, 9, nil, 12, nil])?.jitter == nil)
  #expect(EchoSeries("command failed") == nil)
  #expect(EchoSeries("4 packets transmitted, 0 packets received") == nil)
  #expect(EchoSeries("5 packets transmitted, 6 packets received") == nil)
}
@Test func qualitySummaryWeightsOnlyValidObservationsAndSupportsLegacyRows() throws {
  let old = try JSONDecoder().decode(
    Sample.self, from: Data(#"{"active":true,"time":0,"local":3,"remote":7}"#.utf8))
  #expect(old.quality == nil && QualitySummary([old]).loss == nil)
  let rows = [point(0, 5).sample, point(30, 20).sample, point(60, 8).sample, point(90, nil).sample]
  let totals = QualitySummary(rows)
  #expect(totals.sent == 20 && totals.loss == 25 && totals.jitter == 3)
  #expect(totals.dns == 8 && totals.latency == 8)
  #expect(try JSONDecoder().decode([Sample].self, from: JSONEncoder().encode(rows)) == rows)
}
@Test func realSwitchNeedsThreeFollowupsAndPreservesReceipt() throws {
  var state = preflight(nil)
  let started = try #require(change(&state))
  #expect(started.result == .checking && started.before.count == 3)
  #expect(state.observe(point(80, 12, "B"))?.result == .checking)
  #expect(state.observe(point(90, 8, "B")) == nil)
  #expect(state.observe(point(120, 10, "B"))?.after.count == 2)
  let observation = state.observe(point(150, 14, "B"))
  let final = try #require(observation)
  #expect(final.result == .recovered && final.origin == .automatic && final.id == started.id)
  #expect(final.secondsToReply == 80 && final.after.latency == 12)
  #expect(final.before.loss == 100 && final.after.loss == 0)
  #expect(try JSONDecoder().decode(Impact.self, from: JSONEncoder().encode(final)) == final)
}
@Test func noSwitchDoesNotCreditAgentAndFilteredPingIsNotDowntime() {
  var state = preflight(nil)
  #expect(change(&state, .unavailable) == nil && change(&state, .dryRun) == nil)
  #expect(state.observe(point(90, 15)) == nil)
  #expect(state.observe(point(120, 17)) == nil)
  let event = state.observe(point(150, 18))
  #expect(event?.origin == .unassisted && event?.secondsToReply == 90)
  for t in [180, 210, 240] { #expect(state.observe(point(t, nil, tcp: true)) == nil) }
  for t in [270, 300, 330] { #expect(state.observe(point(t, 11)) == nil) }
}
@Test func ensureNoAttributionAcrossNetworkChangeOrSuspension() {
  for link in [point(80, 8, "C"), point(75, 8, nil), point(180, 8, "B")] {
    var state = preflight(nil)
    _ = change(&state)
    _ = state.observe(point(70, 10, "B"))
    #expect(state.observe(link)?.result == .interrupted)
  }
  var paused = preflight(nil)
  _ = change(&paused)
  #expect(paused.interrupt()?.result == .interrupted)
  #expect(paused.observe(point(120, 10, "B")) == nil)
  var manual = preflight(nil)
  for t in [90, 120, 150] { #expect(manual.observe(point(t, 11, "B")) == nil) }
}
@Test func stableSwitchIsNotAnAutomaticRepair() {
  for (new, result) in [(10.0, Impact.Result.lower), (99, .similar), (160, .higher)] {
    var state = preflight(100)
    _ = change(&state, manual: true)
    _ = state.observe(point(80, new, "B"))
    _ = state.observe(point(110, 500, "B"))
    let final = state.observe(point(140, new, "B"))
    #expect(final?.result == result && final?.origin == .manual)
  }
  var state = preflight(nil)
  _ = change(&state)
  _ = state.observe(point(80, 15, "B"))
  _ = state.observe(point(110, nil, "B"))
  #expect(state.observe(point(140, 17, "B"))?.result == .unstable)
}
@Test func failedOrRolledBackAttemptIsNeverCountedAsRecovered() {
  for (outcome, expected) in [
    (Outcome.restored, Impact.Result.rollback), (.retained, .retained), (.failed, .failed),
    (.cancelled, .interrupted),
  ] {
    var state = preflight(nil)
    #expect(change(&state, outcome)?.result == expected)
    for t in [80, 110, 140] { #expect(state.observe(point(t, 15))?.result != .recovered) }
  }
}

@Test func rollingImpactOnlyCountsVerifiedResults() throws {
  let now = Date(timeIntervalSince1970: 160)
  func measured(_ ms: Double?, new: Double? = 10, manual: Bool = false, backup: Bool = false) throws
    -> Impact
  {
    var t = preflight(ms)
    _ = t.switched(
      at: Date(timeIntervalSince1970: 64), rules: pair(), outcome: .changed, manual: manual,
      backup: backup)
    for i in [80, 110] { _ = t.observe(point(i, new, "B")) }
    let end = t.observe(point(140, new, "B"))
    return try #require(end)
  }
  var reconnect = preflight(nil)
  _ = reconnect.reconnected(
    at: Date(timeIntervalSince1970: 64),
    grant: ReconnectGrant(name: "A", accessPoint: "02:01:02:03:04:05")!, outcome: .changed)
  var natural = preflight(nil)
  for i in [80, 110] {
    _ = natural.observe(point(i, 8))
    _ = reconnect.observe(point(i, 8))
  }
  let reconnected = reconnect.observe(point(140, 8))
  let recovery = try #require(reconnected)
  let returned = natural.observe(point(140, 8))
  let alone = try #require(returned)
  var unfinished = preflight(nil)
  let pending = try #require(change(&unfinished))
  var failure = preflight(nil)
  let failed = try #require(change(&failure, .failed))
  let items = try [
    measured(100), measured(70, backup: true), measured(nil, manual: true), measured(10),
    measured(nil, new: nil), recovery, recovery, alone, pending, failed,
  ]
  let stats = ImpactSummary(items, now: now)
  #expect(stats.attempts == 7 && stats.improved == 3 && stats.unassisted == 1)
  #expect(stats.recovered == 1 && stats.faster == 2 && stats.medianReduction == 75)
  #expect(ImpactSummary(items, now: now.addingTimeInterval(604800)).attempts == 0)
  #expect(ImpactSummary(items, now: .distantPast).improved == 0)
  #expect(ImpactSummary([], now: now).medianReduction == nil)
}
@Test func firstFollowupMustBeTimely() {
  var tracker = preflight(nil)
  _ = change(&tracker)
  #expect(tracker.observe(point(301, 8, "B"))?.result == .interrupted)
  for i in [331, 361] { #expect(tracker.observe(point(i, 8, "B")) == nil) }
}
