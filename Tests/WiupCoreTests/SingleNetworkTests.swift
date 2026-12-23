import Foundation
import Testing

@testable import WiupCore

private let allowed = ReconnectGrant(name: "A", accessPoint: "02:AB:00:00:00:01")!
private func at(_ n: Int) -> Date { Date(timeIntervalSince1970: Double(n)) }
private func signal(
  _ n: Int, ok: Bool = false, tcp: Bool = false, gateway: Bool = false, dbm: Int? = -60,
  name: String? = "A", active: Bool = true
) -> Link {
  let count = ok ? 5 : 0
  let echoes = EchoSeries(
    "5 packets transmitted, \(count) packets received, \(ok ? 0 : 100).0% packet loss")
  return Link(
    name,
    Sample(
      time: at(n), dbm: dbm, local: ok || gateway ? 6 : nil, remote: ok ? 8 : nil, active: active,
      quality: Quality(echoes: echoes, lookupMS: nil, tcpReached: tcp)))
}
extension ReconnectPolicy {
  fileprivate mutating func check(
    _ link: Link, bssid: String? = allowed.id, grant: ReconnectGrant? = allowed,
    blocked: Bool = false, responding: Bool = false, stamp: Date? = nil
  ) -> Bool {
    eligible(
      link, accessPoint: bssid, grant: grant, blocked: blocked, routerResponded: responding,
      lastAction: stamp)
  }
}
private func primed() -> ReconnectPolicy {
  var p = ReconnectPolicy()
  for n in [0, 30, 60] { _ = p.check(signal(n, ok: n == 0)) }
  return p
}
@Test func approvalRequiresBothIdentifiers() throws {
  #expect(allowed.id == "02:ab:00:00:00:01")
  #expect(
    try JSONDecoder().decode(ReconnectGrant.self, from: JSONEncoder().encode(allowed)) == allowed)
  for address in ["", "random", "ff:ff:ff:ff:ff:ff", "00:00:00:00:00:00"] {
    #expect(ReconnectGrant(name: "A", accessPoint: address) == nil)
  }
  #expect(ReconnectGrant(name: "-option", accessPoint: allowed.id) == nil)
}
@Test func retryNeedsBaselineThenThreeFailuresAndNewBaselineToRepeat() {
  var policy = ReconnectPolicy()
  let attempts = (0...10).filter { n in policy.check(signal(n * 30, ok: n == 4)) }
  #expect(attempts == [7])
}
@Test func reconnectExcludesPartialFailuresAndUnknowns() {
  let partial = [
    signal(90, tcp: true), signal(90, gateway: true), signal(90, dbm: -71), signal(90, dbm: nil),
    signal(90, active: false), signal(90, ok: true), signal(90, name: "B"), signal(90, name: nil),
    signal(151), signal(61), Link("A", Sample(time: at(90), dbm: -60, local: nil, remote: nil)),
  ]
  for link in partial {
    var p = primed()
    let result = p.check(link)
    #expect(!result)
    let next = p.check(signal(180))
    #expect(!next)
  }
}
@Test func reconnectRespectsGrantChangingRouteRouterAndCooldown() {
  let failures: [(inout ReconnectPolicy) -> Bool] = [
    { $0.check(signal(90), bssid: nil) }, { $0.check(signal(90), bssid: "02:ab:00:00:00:02") },
    { $0.check(signal(90), grant: nil) }, { $0.check(signal(90), blocked: true) },
    { $0.check(signal(90), responding: true) }, { $0.check(signal(90), stamp: at(-3509)) },
  ]
  for failure in failures {
    var p = primed()
    let result = failure(&p)
    #expect(!result)
  }
  var p = primed()
  let eligible = p.check(signal(90), stamp: at(-3510))
  #expect(eligible)
}
@Test func oldGoodReadingExpires() {
  var p = ReconnectPolicy()
  let attempts = (0...33).filter { n in p.check(signal(n * 30, ok: n == 0, gateway: n < 31)) }
  #expect(attempts.isEmpty)
}
private final class MockRejoin: ReconnectAdapter {
  var ready = true
  var associated = true
  var calls = 0
  var starts = 0
  var replies: [Link] = []
  func readyToReconnect(_ grant: ReconnectGrant) -> Bool { ready }
  func stillAssociated(_ grant: ReconnectGrant) -> Bool { associated }
  func rejoin(_ grant: ReconnectGrant, started: () -> Void) -> Bool {
    started()
    calls += 1
    return true
  }
  func verifyRejoin() -> Link { replies.removeFirst() }
  func run(_ reserve: () -> Bool = { true }) -> Outcome {
    Reconnect.run(allowed, adapter: self, reserve: reserve, started: { self.starts += 1 })
  }
}
@Test func neverDropsLinkOnFailedPreflightStorageOrNetworkChange() {
  let mock = MockRejoin()
  mock.ready = false
  #expect(mock.run() == .unavailable)
  mock.ready = true
  #expect(mock.run({ false }) == .cancelled)
  #expect(
    mock.run({
      mock.associated = false
      return true
    }) == .cancelled)
  #expect(mock.calls == 0 && mock.starts == 0)
}
@Test func requiresTwoConsecutiveRepliesAndStopsAtDifferentSSID() {
  let mock = MockRejoin()
  let good = signal(120, ok: true)
  mock.replies = [good, signal(123), good]
  #expect(mock.run() == .failed)
  mock.replies = [signal(120, ok: true, name: "B")]
  #expect(mock.run() == .cancelled)
  mock.replies = [signal(120, name: nil), good, good]
  #expect(mock.run() == .changed)
  #expect(mock.calls == 3 && mock.starts == 3)
}
@Test func sameSSIDRecoveryHasItsOwnRecord() {
  var t = ImpactTracker()
  for n in [0, 30, 60] { _ = t.observe(signal(n)) }
  let start = t.reconnected(at: at(65), grant: allowed, outcome: .changed)
  #expect(start?.origin == .reconnect && start?.before.count == 3)
  _ = t.observe(signal(90, ok: true))
  _ = t.observe(signal(120, ok: true))
  let end = t.observe(signal(150, ok: true))
  #expect(end?.id == start?.id && end?.result == .recovered && end?.origin == .reconnect)
}
@Test func lowBandOverlapIgnoresWeakSignalsAndAvoidsUnsupportedSuggestions() {
  let radios: [ChannelSurvey.Radio] = [.init(1, -56), .init(4, -66), .init(5, -91), .init(6, -65)]
  let result = ChannelSurvey(band: .low, channel: 1, supported: [1, 6, 11], others: radios)
  #expect(result?.nearby == 2 && result?.alternative == 11)
  #expect(
    ChannelSurvey(band: .low, channel: 1, supported: [1, 6], others: radios)?.alternative == nil)
  #expect(ChannelSurvey(band: .low, channel: 14, supported: [1, 6], others: []) == nil)
}
@Test func highBandGroupsAdjacentPrimariesAndSkipsWeakOrTiedEvidence() {
  func alt(_ radios: [ChannelSurvey.Radio]) -> Int? {
    ChannelSurvey(band: .high, channel: 44, supported: [36, 149], others: radios)?.alternative
  }
  #expect(alt([.init(36, -60)]) == 149)
  #expect(alt([.init(36, -60), .init(157, -60)]) == nil)
  #expect(alt([.init(36, -81)]) == nil)
  #expect(alt([]) == nil)
}

@Test func missingCountersResetsAndActiveTrafficPreventReconnect() {
  let initial = ByteCount(100, 100)
  #expect(ReconnectPolicy.quiet(before: initial, after: ByteCount(120, 200)))
  for later: ByteCount? in [
    nil, ByteCount(2, 100), ByteCount(100, 1), ByteCount(32868, 100), ByteCount(100, 32868),
  ] {
    #expect(!ReconnectPolicy.quiet(before: initial, after: later))
  }
}

@Test func extraChecksOnlyDelayAnOtherwiseEligibleRejoin() {
  for extra in [true, false] {
    var policy = ReconnectPolicy()
    var attempts: [Int] = []
    for n in 0...8 {
      let link = signal(30 * n, ok: n == 0)
      if policy.eligible(
        link, accessPoint: allowed.id, grant: allowed, blocked: false,
        routerResponded: false, lastAction: nil, requireExtraChecks: extra)
      {
        attempts.append(n)
      }
    }
    #expect(attempts == (extra ? [5] : [3]))
  }
}
@Test func extraChecksCannotOverrideCooldownOrMissingGrant() {
  for mode in 0...2 {
    var policy = ReconnectPolicy()
    for n in 0...10 {
      let tried = policy.eligible(
        signal(n * 30, ok: n == 0), accessPoint: allowed.id,
        grant: mode == 0 ? nil : allowed, blocked: mode == 1, routerResponded: false,
        lastAction: mode == 2 ? at(0) : nil, requireExtraChecks: true)
      #expect(!tried)
    }
  }
}
