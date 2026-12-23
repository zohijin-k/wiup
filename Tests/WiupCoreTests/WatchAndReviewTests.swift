import Foundation
import Testing

@testable import WiupCore

struct WatchAndReviewTests {
  let key = ReconnectGrant(name: "Lab", accessPoint: "02:01:02:03:04:05")!
  let other = ReconnectGrant(name: "Lab", accessPoint: "02:01:02:03:04:06")!
  let now = Date()
  var reference: ReferenceLatency { ReferenceLatency(Array(repeating: 10, count: 20), span: 570) }
  func row(_ n: Int, _ ms: Int?, dbm: Int = -57, local: Double = 3, lost: Int = 0) -> Sample {
    let count = ms == nil ? 0 : 5 - lost
    let data =
      (0..<count).map { "icmp_seq=\($0) time=\(ms ?? 0) ms\n" }.joined()
      + "5 packets transmitted, \(count) packets received, 0% packet loss"
    return Sample(
      time: now.addingTimeInterval(Double(n * 30)), dbm: dbm, local: local,
      remote: ms.map(Double.init), quality: Quality(echoes: EchoSeries(data), lookupMS: 2))
  }
  func trend(_ values: [Int], useReference: Bool = true) -> EarlyWatch {
    var watch = EarlyWatch()
    for (n, value) in values.enumerated() {
      watch.observe(
        row(n, value), key: key, eligible: true, reference: useReference ? reference : nil)
    }
    return watch
  }
  @Test func latencyIncreaseBeforeHighThreshold() {
    let watch = trend([10, 14, 18, 22, 26])
    #expect(watch.signal?.kind == .latency)
    #expect(watch.signal?.to == 26)
    let monitor = Monitor([row(4, 26)], now: now.addingTimeInterval(120))
    let menu = QuickStatus(monitor, watch: watch.signal)
    #expect(menu.action == nil && menu.indicator == .normal)
    #expect(QuickStatus(monitor, remedy: .portal, watch: watch.signal).title == Remedy.portal.title)
  }
  @Test func noExtrapolationFromSpikePlateauOrMissingReference() {
    #expect(trend([10, 14, 18, 22, 26], useReference: false).signal == nil)
    #expect(trend([10, 10, 10, 11, 27]).signal == nil)
    #expect(trend([10, 16, 21, 26, 26]).signal == nil)
    #expect(trend([10, 17, 12, 22, 28]).signal == nil)
    #expect(trend([10, 18, 21, 25, 35]).signal == nil)
  }
  @Test func weakSignalMustCoincideWithRouterChange() {
    for slow in [true, false] {
      var watch = EarlyWatch()
      for i in 0...4 {
        watch.observe(
          row(i, 10, dbm: -59 - i * 3, local: slow ? Double(i * 3 + 3) : 3), key: key,
          eligible: true, reference: nil)
      }
      #expect(watch.signal?.kind == (slow ? .signal : nil))
    }
  }
  @Test func interruptedWindowsHaveNoSignal() {
    for mode in 0...5 {
      var watch = trend([10, 14, 18, 22])
      watch.observe(
        row(mode == 0 ? 7 : 4, 26, lost: mode == 1 ? 1 : 0),
        key: mode == 2 ? other : mode == 3 ? nil : key, eligible: mode != 4,
        reference: mode == 5 ? nil : reference)
      #expect(watch.signal == nil)
    }
  }
  private func audit(
    backup: Bool = false, lower: Bool = false, stop: Int = 10, change: Int? = nil,
    bad: Set<Int> = [], skip: Set<Int> = [], loss: Int? = nil, missing: Set<Int> = [],
    router: Set<Int> = [], unchanged: Bool = false
  ) -> Impact {
    var t = ImpactTracker()
    for n in -3 ... -1 { _ = t.observe(Link(key.name, row(n, lower ? 80 : nil))) }
    var rules = Rules()
    rules.source = key.name
    rules.target = "Secondary"
    let target = backup ? ReconnectGrant(name: rules.target, accessPoint: other.id)! : key
    var item =
      backup
      ? t.switched(at: now, rules: rules, outcome: .changed, manual: false, backup: true)!
      : t.reconnected(at: now, grant: key, outcome: .changed)!
    var check = ActionReview(target: target, receipt: item)
    for n in 0...stop where !skip.contains(n) {
      let sample = row(
        n, bad.contains(n) ? 170 : (unchanged ? 80 : 15),
        local: router.contains(n) ? 81 : 3, lost: loss == n || missing.contains(n) ? 1 : 0)
      let next = t.observe(Link(target.name, sample))
      if let next { item = next }
      let result = check.observe(sample, key: change == n ? other : target, receipt: next)
      item.record(result, finding: check.finding)
      if result != .pending { break }
    }
    return item
  }
  @Test func fullFiveMinutesForRecoveryAndLatency() {
    #expect(audit(stop: 9).followUp == .pending)
    #expect(audit().followUp == .sustained)
    #expect(audit(backup: true).followUp == .sustained)
    #expect(audit(lower: true).followUp == .sustained)
    #expect(audit(lower: true, bad: [8]).followUp == .sustained)
  }
  @Test func stopWhenCoverageBreaksOrGainFades() {
    #expect(audit(change: 5).followUp == .interrupted)
    #expect(audit(skip: [5, 6, 7]).followUp == .interrupted)
    #expect(audit(bad: [4, 5]).followUp == .noGain)
    #expect(audit(loss: 2).followUp == .noGain)
    #expect(audit(loss: 10).followUp == .pending)
  }
  @Test func oldAndRestartedReceiptsDoNotClaimSuccess() throws {
    let item = audit()
    let data = try JSONEncoder().encode(item)
    let copy = try JSONDecoder().decode(Impact.self, from: data)
    #expect(copy == item)
    var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    object.removeValue(forKey: "followUp")
    let old = try JSONDecoder().decode(
      Impact.self, from: JSONSerialization.data(withJSONObject: object))
    #expect(old.followUp == nil)
    var unfinished = audit(stop: 5)
    unfinished.interrupt()
    #expect(unfinished.followUp == .interrupted && unfinished.result == .recovered)
    let stats = ImpactSummary(
      [item, copy, unfinished, audit(stop: 5), audit(lower: true, bad: [4, 5])], now: now)
    #expect(stats.attempts == 4 && stats.improved == 4 && stats.sustained == 1)
    #expect(stats.interrupted == 1 && stats.pending == 1)
    #expect(ImpactSummary([old], now: now).sustained == 0)
  }

  @Test func distinguishInitialChangeFromLaterSymptoms() {
    #expect(audit(lower: true, unchanged: true).finding == .initial)
    #expect(audit(loss: 2).finding == .initialLoss)
    #expect(audit(bad: [4, 5]).finding == .latency)
    #expect(audit(missing: [4, 5]).finding == .loss)
    #expect(audit(router: [4, 5]).finding == .router)
    #expect(audit(bad: [4, 5], missing: [4, 5], router: [4, 5]).finding == .router)
    #expect(audit(bad: [4], router: [5]).finding == .mixed)
  }
  @Test func oneSpikeAndInterruptedObservationAreNotDiagnoses() {
    for item in [
      audit(bad: [4, 6]), audit(change: 5, bad: [4]), audit(stop: 4, bad: [4]),
      audit(skip: [5, 6, 7], router: [4, 8]),
    ] {
      #expect(item.followUp != .noGain)
      #expect(item.finding == nil)
    }
    #expect(audit(bad: [4], missing: [6, 7]).finding == .loss)
  }
  @Test func storedFindingsRemainOptionalAndTerminal() throws {
    var item = audit(router: [4, 5])
    item.record(.noGain, finding: .latency)
    #expect(item.finding == .router)
    let data = try JSONEncoder().encode(item)
    #expect(try JSONDecoder().decode(Impact.self, from: data) == item)
    var old = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    old.removeValue(forKey: "finding")
    let legacy = try JSONDecoder().decode(
      Impact.self, from: JSONSerialization.data(withJSONObject: old))
    #expect(legacy.followUp == .noGain && legacy.finding == nil)
    var pending = audit(stop: 4)
    pending.record(.interrupted, finding: .latency)
    #expect(pending.finding == nil)
  }
}
