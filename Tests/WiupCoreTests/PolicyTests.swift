import Foundation
import Testing

@testable import WiupCore

private func rules(_ mode: Mode = .automatic) -> Rules {
  var r = Rules()
  r.mode = mode
  r.source = "Home"
  r.target = "Home 5G"
  return r
}
private func link(_ name: String? = "Home", _ time: Double = 0, ok: Bool = true) -> Link {
  Link(
    name, Sample(time: Date(timeIntervalSince1970: time), dbm: -68, local: 5, remote: ok ? 12 : nil)
  )
}
private final class Fake: Adapter {
  var name: String? = "Home"
  var available = true
  var hold: ActivityHold?
  var late: ActivityHold?
  var lateAfterFirst: ActivityHold?
  var refuses = false
  var changes = [String]()
  var responses = [Link]()
  func current() -> String? { name }
  func ready(_ rules: Rules) -> Bool { available }
  func activity() -> ActivityHold? { hold }
  func lateActivity() -> ActivityHold? { late }
  func join(_ name: String, proceed: () -> Bool) -> Bool {
    guard !refuses, proceed() else { return false }
    late = lateAfterFirst
    changes.append(name)
    self.name = name
    return true
  }
  func verify() -> Link {
    let next = responses.isEmpty ? link(name) : responses.removeFirst()
    name = next.name
    return next
  }
}

@Test func requiresConsent() {
  for mode in [Mode.monitor, .preview] {
    let fake = Fake()
    let outcome = Recovery.run(rules(mode), adapter: fake) {
      Issue.record("unexpected write")
      return false
    }
    #expect(outcome == (mode == .preview ? .dryRun : .unavailable))
    #expect(fake.changes.isEmpty)
  }
}
@Test func requiresSamples() {
  var policy = Policy()
  let checks = [0, 30, 60, 90].map {
    policy.eligible(link("Home", Double($0)), rules: rules(), lastAction: nil)
  }
  #expect(checks == [false, false, true, false])
}
@Test func interruptsStreak() {
  for other in [link(nil, 60), link("Cafe", 60), link("Home", 500)] {
    var p = Policy()
    for l in [link(), link("Home", 30), other, link("Home", 90)] {
      let ready = p.eligible(l, rules: rules(), lastAction: nil)
      #expect(!ready)
    }
  }
}
@Test func cooldownSurvivesNewSession() {
  var p = Policy()
  for t in [100.0, 130, 160] {
    let ready = p.eligible(
      link("Home", t), rules: rules(), lastAction: Date(timeIntervalSince1970: 0))
    #expect(!ready)
  }
}
@Test func verifiesSwitch() {
  let fake = Fake()
  #expect(Recovery.run(rules(), adapter: fake) { true } == .changed)
  #expect(fake.changes == ["Home 5G"])
}
@Test func rollsBack() {
  let fake = Fake()
  fake.responses = Array(repeating: link("Home 5G", ok: false), count: 3)
  #expect(Recovery.run(rules(), adapter: fake) { true } == .restored)
  #expect(fake.changes == ["Home 5G", "Home"])
}
@Test func ignoresManualSwitch() {
  let fake = Fake()
  fake.responses = [link("Guest")]
  #expect(Recovery.run(rules(), adapter: fake) { true } == .cancelled)
  #expect(fake.changes.count == 1)
}
@Test func safeFailure() {
  let fake = Fake()
  #expect(Recovery.run(rules(), adapter: fake) { false } == .cancelled)
  fake.available = false
  #expect(Recovery.run(rules(), adapter: fake) { true } == .unavailable)
  #expect(fake.changes.isEmpty)
}
@Test func holdsWhileMacIsInUse() {
  for hold in ActivityHold.allCases {
    for mode in [Mode.automatic, .preview] {
      let fake = Fake()
      fake.hold = hold
      // A hold must not consume the one-hour cooldown.
      let outcome = Recovery.run(
        rules(mode), adapter: fake, willJoin: { Issue.record("unexpected switch") },
        reserve: {
          Issue.record("unexpected write")
          return true
        })
      #expect(outcome == hold.outcome && outcome.hold == hold)
      #expect(fake.changes.isEmpty)
    }
  }
  let fake = Fake()
  fake.hold = .audio
  #expect(Recovery.run(rules(), adapter: fake) { true } == .heldForAudio)
  fake.hold = nil
  #expect(Recovery.run(rules(), adapter: fake) { true } == .changed)
}
@Test func lateCallStopsBeforeTheChangeAndReleasesCooldown() {
  let fake = Fake()
  fake.late = .audio
  var steps = [String]()
  let outcome = Recovery.run(
    rules(), adapter: fake, release: { steps.append("release") },
    reserve: {
      steps.append("reserve")
      return true
    })
  #expect(outcome == .heldForAudio)
  #expect(steps == ["reserve", "release"])
  #expect(fake.changes.isEmpty && fake.name == "Home")
}
@Test func realAttemptsKeepCooldown() {
  // Refused, verified and rolled back. A call during rollback must not strand the Mac.
  for (refuses, responses, expected) in [
    (true, [], Outcome.cancelled), (false, [], .changed),
    (false, Array(repeating: link("Home 5G", ok: false), count: 3), .restored),
  ] {
    let fake = Fake()
    fake.refuses = refuses
    fake.responses = responses
    fake.lateAfterFirst = .audio
    let outcome = Recovery.run(
      rules(), adapter: fake, release: { Issue.record("cooldown released") }, reserve: { true })
    #expect(outcome == expected)
  }
}
@Test func unavailableNetworkIsNotReportedAsHeld() {
  let fake = Fake()
  fake.available = false
  fake.hold = .audio
  let outcome = Recovery.run(rules(), adapter: fake) { true }
  #expect(outcome == .unavailable && outcome.hold == nil)
}
@Test func heldSwitchIsReconsideredAfterThreeObservations() {
  var policy = Policy()
  let checks = (0..<6).map {
    policy.eligible(link("Home", Double($0 * 30)), rules: rules(), lastAction: nil)
  }
  #expect(checks == [false, false, true, false, false, true])
}
@Test func invalidNames() {
  for name in ["", "-help", "Home", "abc\n", String(repeating: "A", count: 33)] {
    var r = rules()
    r.target = name
    #expect(!r.valid)
  }
}
@Test func parseTools() {
  #expect(Parsing.ping("round-trip min/avg/max/stddev = 2.7/3.1/4.0/0.3 ms") == 3.1)
  #expect(Parsing.ping("100% packet loss") == nil)
  #expect(
    Parsing.speed(Data(#"{"dl_throughput":80200000,"ul_throughput":42000000}"#.utf8))?.down == 80.2)
}
@Test func needsConsecutivePasses() {
  let fake = Fake()
  fake.responses = [link("Home 5G"), link("Home 5G", ok: false), link("Home 5G")]
  #expect(Recovery.run(rules(), adapter: fake) { true } == .restored)
}
@Test func confirmsFailureToRestore() {
  let fake = Fake()
  fake.responses = Array(repeating: link("Home 5G", ok: false), count: 5)
  #expect(Recovery.run(rules(), adapter: fake) { true } == .failed)
  #expect(fake.changes.count == 2)
}
@Test func missingWifiDoesNotMeanOutage() {
  #expect(Sample(dbm: nil, local: nil, remote: nil, active: false).health == .unknown)
  #expect(Sample(dbm: -73, local: 4, remote: nil).health == .offline)
  #expect(Sample(dbm: -80, local: 4, remote: 18).health == .weak)
  #expect(Sample(dbm: -51, local: 4, remote: 18).health == .healthy)
}

@Test func incidentOnlyChangesOnSchedule() {
  var state = Incident()
  #expect(state.observe(link(ok: false).sample, scheduled: true) == .opened)
  #expect(state.observe(link("Home", 30, ok: false).sample, scheduled: true) == nil)
  #expect(state.observe(link("Home", 45).sample, scheduled: false) == nil)
  let offline = Sample(dbm: nil, local: nil, remote: nil, active: false)
  #expect(state.observe(offline, scheduled: true) == nil)
  #expect(state.observe(link("Home", 60).sample, scheduled: true) == .recovered(60))
  #expect(state.observe(link("Home", 90).sample, scheduled: true) == nil)
}
@Test func staleAndPausedAreUnknown() {
  let s = link().sample
  #expect(Monitor([s], now: s.time.addingTimeInterval(91)).count(.unknown) == 3)
  #expect(Monitor([s], now: s.time, paused: true).recent.isEmpty)
  #expect(Monitor([s], now: s.time).count(.good) == 3)
}
@Test func fiveSampleWindow() {
  let rows = [4, 200, 8, 180, 24, 156].enumerated().map { i, x in
    Sample(time: Date(timeIntervalSince1970: Double(i * 30)), dbm: -67, local: 6, remote: Double(x))
  }
  let m = Monitor(rows, now: rows.last!.time)
  #expect(m.repeated(.internet))
  #expect(!m.repeated(.router))
  #expect(Zone.internet.readings(m.recent) == [156, 113.6, 200])
  #expect(m.count(.caution) == 1)
}
@Test func missingRouterReplyIsNotInternetFailure() {
  let s = Sample(dbm: -70, local: nil, remote: 8)
  #expect(Zone.router.lamp(s) == .unknown)
  #expect(Zone.internet.lamp(s) == .good)
  #expect(Zone.internet.lamp(link(ok: false).sample) == .failure)
}

@Test func indicatorDistinguishesNetworkAndRepair() {
  let now = Date()
  let healthy = Monitor([Sample(time: now, dbm: -67, local: 4, remote: 12)], now: now)
  let weak = Monitor([Sample(time: now, dbm: -80, local: 4, remote: 12)], now: now)
  let down = Monitor([Sample(time: now, dbm: -67, local: 4, remote: nil)], now: now)
  let missing = Monitor([Sample(time: now, dbm: -67, local: nil, remote: 12)], now: now)
  #expect(Indicator.resolve(healthy, paused: false, repairing: false) == .normal)
  #expect(Indicator.resolve(weak, paused: false, repairing: false) == .normal)
  #expect(Indicator.resolve(down, paused: false, repairing: false) == .normal)
  #expect(Indicator.resolve(down, paused: false, repairing: false, remedy: .upstream) == .degraded)
  #expect(Indicator.resolve(down, paused: false, repairing: true) == .repairing)
  #expect(Indicator.resolve(healthy, paused: true, repairing: false) == .inactive)
  #expect(Indicator.resolve(missing, paused: false, repairing: false) == .inactive)
  #expect(Indicator.resolve(Monitor([]), paused: false, repairing: false) == .inactive)
}
@Test func previewAndRejectedSwitchNeverAnimate() {
  var calls = 0
  let fake = Fake()
  _ = Recovery.run(rules(.preview), adapter: fake, willJoin: { calls += 1 }, reserve: { true })
  _ = Recovery.run(rules(), adapter: fake, willJoin: { calls += 1 }, reserve: { false })
  #expect(calls == 0)
  _ = Recovery.run(
    rules(), adapter: fake,
    willJoin: {
      calls += 1
      #expect(fake.changes.isEmpty)
    }, reserve: { true })
  #expect(calls == 1)
}
@Test func risingDotTimingAndAccessibleFallback() {
  let bottom = Indicator.degraded.restY
  let top = Indicator.normal.restY
  #expect(top < Indicator.repairing.restY && Indicator.repairing.restY < bottom)
  #expect(Indicator.normal.y(elapsed: 0, from: bottom, reduceMotion: false) == bottom)
  #expect(abs(Indicator.normal.y(elapsed: 1, from: bottom, reduceMotion: false) - top) < 0.0001)
  #expect(Indicator.degraded.y(elapsed: 0.15, from: top, reduceMotion: false) > top)
  for time in stride(from: 0.0, to: 5.0, by: 0.05) {
    let moving = Indicator.repairing.y(elapsed: time, from: bottom, reduceMotion: false)
    #expect(moving <= bottom && moving > top)
    #expect(
      Indicator.repairing.y(elapsed: time, from: bottom, reduceMotion: true)
        == Indicator.repairing.restY)
  }
  #expect(
    Indicator.repairing.y(elapsed: 0.7, from: bottom, reduceMotion: false)
      < Indicator.repairing.restY)
  #expect(
    Indicator.repairing.y(elapsed: 1.4, from: bottom, reduceMotion: false)
      > Indicator.repairing.restY)
}

@Test func trendLeavesGapsAndDropsOldSamples() {
  let times = [0, 120, 805, 835, 865, 895, 925]
  let rows = times.map { t in
    Sample(
      time: Date(timeIntervalSince1970: Double(t)), dbm: -66, local: 4, remote: t == 865 ? nil : 10)
  }
  let trend = Trend(zone: .internet, samples: rows, now: rows.last!.time)
  #expect(trend.segments.map(\.count) == [2, 2, 1])
  #expect(trend.segments.first?.first?.x == 1)
  let wifi = Trend(zone: .wifi, samples: rows, now: rows.last!.time)
  #expect(wifi.segments.map(\.count) == [5, 1])
  #expect(wifi.floor < -66 && wifi.ceiling > -66)
}

@Test func signalArcsMatchTheLatestUsableReading() {
  let now = Date()
  func level(_ dbm: Int?, age: Double = 0, paused: Bool = false, active: Bool = true) -> Int {
    let sample = Sample(
      time: now.addingTimeInterval(-age), dbm: dbm, local: nil, remote: nil, active: active)
    return Monitor([sample], now: now, paused: paused).signalArcs
  }
  #expect(level(-60) == 3)
  #expect(level(-61) == 2)
  #expect(level(-70) == 2)
  #expect(level(-76) == 1)
  #expect(level(nil) == 0)
  #expect(level(-45, age: 91) == 0)
  #expect(level(-45, paused: true) == 0)
  #expect(level(-45, active: false) == 0)
}
