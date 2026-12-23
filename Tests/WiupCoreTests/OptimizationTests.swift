import Foundation
import Testing

@testable import WiupCore

private let a = ReconnectGrant(name: "Studio", accessPoint: "02:01:01:01:01:01")!
private let b = ReconnectGrant(name: "Loft", accessPoint: "02:01:01:01:01:02")!
private let other = ReconnectGrant(name: b.name, accessPoint: "02:01:01:01:01:03")!
private var direction: Rules {
  var r = Rules()
  r.mode = .automatic
  r.source = a.name
  r.target = b.name
  return r
}
private func at(_ seconds: Int) -> Date { Date(timeIntervalSince1970: Double(seconds)) }
private func sample(
  _ seconds: Int, _ latency: Double? = 98, dbm: Int = -79, local: Double? = 90, received: Int = 5
) -> Sample {
  Sample(
    time: at(seconds), dbm: dbm, local: local, remote: latency,
    quality: Quality(
      echoes: EchoSeries("5 packets transmitted, \(received) packets received, 0.0% packet loss"),
      lookupMS: 4))
}
private func registered(
  _ key: ReconnectGrant = a, count: Int = 20, center: Double = 10, start: Int = -600
) -> Place {
  var p = Place(key: key, label: key.name, personal: true)
  for n in 0..<count {
    p.record(
      Link(key.name, sample(start + 30 * n, center + (n % 2 == 0 ? -1 : 1), dbm: -50, local: 4)),
      key: key, portal: false)
  }
  return p
}
private func places(_ target: Place = registered(b)) -> PlaceBook {
  var book = PlaceBook()
  book.save(registered())
  book.save(target)
  return book
}
@Test func referenceUsesOnlyEarlierEligiblePoints() throws {
  var p = registered()
  let r = p.reference(before: at(0))
  #expect(r.median == 10 && r.deviation == 1 && r.high == 30 && r.low == 22)
  #expect(p.reference(before: at(-30)).median == nil)
  #expect(registered(count: 19).reference(before: at(0)).median == nil)
  #expect(p.reference(before: at(604801)).count == 0)
  p.record(Link(a.name, sample(0, 130)), key: a, portal: false, exclude: true)
  p.record(Link(a.name, sample(30, 11)), key: a, portal: true)
  let copy = try JSONDecoder().decode(Place.self, from: JSONEncoder().encode(p))
  #expect(copy.reference(before: at(60)) == r && copy.stats(at(60)).count == 22)
  p.clear()
  #expect(p.reference(before: at(60)).count == 0)
}
@Test func typicalLatencyDependsOnPlaceAndDispersion() {
  let regular = registered(center: 60)
  #expect(regular.reference(before: at(0)).high == 120)
  let noisy = ReferenceLatency(Array(repeating: [2.0, 18.0], count: 10).flatMap { $0 }, span: 600)
  #expect(noisy.high == 58)
  #expect(ReferenceLatency(Array(repeating: 12, count: 20), span: 539).median == nil)
  var state = PersonalLatency()
  for i in 0...4 { state.observe(sample(i * 30, 100), place: regular, eligible: true) }
  #expect(!state.delayed)
}
@Test func delayHasHysteresisAndDoesNotLearnOngoingIssue() {
  var state = PersonalLatency()
  var p = registered()
  var events = [PersonalLatency.Change]()
  for (n, v) in [34, 10, 30, 30, 30, 22, 23, 22, 22].enumerated() {
    let s = sample(30 * n, Double(v))
    state.observe(s, place: p, eligible: true)
    p.record(Link(a.name, s), key: a, portal: false, exclude: state.exclude)
    if let event = state.change { events.append(event) }
    if n == 7 { #expect(state.delayed) }
  }
  #expect(events == [.opened, .recovered])
  #expect(p.reference(before: at(280)).count == 24)
}
@Test func associationAndGapBreakStreaks() {
  for issue in 0...4 {
    var state = PersonalLatency()
    for t in [0, 30, 33] { state.observe(sample(t), place: registered(), eligible: true) }
    #expect(!state.delayed)
    let point = sample(issue == 0 ? 121 : 60, issue == 3 ? nil : 100)
    state.observe(
      point, place: issue == 1 ? registered(b) : registered(), eligible: issue != 2 && issue != 4)
    #expect(!state.delayed)
  }
}
@Test func longDelayStartsNewLearningWindow() {
  var state = PersonalLatency()
  var p = registered()
  for t in stride(from: 0, through: 1800, by: 30) {
    let s = sample(t)
    state.observe(s, place: p, eligible: true)
    p.record(
      Link(a.name, s), key: a, portal: false, exclude: state.exclude,
      restart: state.change == .persistent)
  }
  #expect(state.change == .persistent && !state.delayed)
  #expect(p.reference(before: at(1801)).count == 1)
  #expect(p.stats(at(1801)).count == 81)
}
@Test func pinBothRadiosAndDenyAmbiguousOrRestrictedTargets() throws {
  var book = places()
  let pair = try #require(QualityPair(direction, book: book))
  #expect(pair.matches(targetRadios: [b.id], signal: -76, other: -70))
  #expect(!pair.matches(targetRadios: [b.id, other.id], signal: -79, other: -60))
  #expect(!pair.matches(targetRadios: [nil], signal: -79, other: -60))
  #expect(!pair.matches(targetRadios: [b.id], signal: -79, other: -71))
  #expect(!pair.matches(targetRadios: [b.id], signal: -74, other: -50))
  book.save(registered(other))
  #expect(QualityPair(direction, book: book) == nil)
  book.remove(other)
  var restricted = registered(b)
  restricted.configure(.observe)
  book.save(restricted)
  #expect(QualityPair(direction, book: book) == nil)
  #expect(
    QualityPair(direction, book: places(Place(key: b, label: "Public", personal: false))) == nil)
  #expect(QualityPair(Rules(), book: book) == nil)
}
private func advise(
  _ samples: [Sample], book: PlaceBook = places(), audioBusy: Set<Int> = [], busy: Set<Int> = [],
  blocked: Bool = false, key: ReconnectGrant? = a, last: Date? = nil, hold: Date? = nil
) -> ChoicePolicy.Decision {
  var state = ChoicePolicy()
  var decision = ChoicePolicy.Decision.stay
  var bytes: UInt64 = 0
  for (i, s) in samples.enumerated() {
    bytes += busy.contains(i) ? 131072 : 1100
    decision = state.observe(
      s, key: key, pair: QualityPair(direction, book: book), book: book,
      allowed: !blocked, idleAudio: !audioBusy.contains(i), bytes: ByteCount(bytes, bytes),
      lastAction: last, holdUntil: hold)
  }
  return decision
}
@Test func requireQuietWirelessProblemAndEvidenceOfGain() {
  let rows = [0, 30, 60, 90].map { sample($0) }
  #expect(advise(rows) == .consider)
  #expect(advise(rows, book: places(registered(b, count: 9))) == .insufficient)
  #expect(advise(rows, book: places(registered(b, center: 82))) == .insufficient)
  #expect(advise(rows, book: places(registered(b, start: -90000))) == .insufficient)
  #expect(advise(rows, blocked: true) == .stay)
  #expect(advise(rows, key: nil) == .stay)
  #expect(advise(rows, last: at(-120)) == .stay)
  #expect(advise(rows, hold: at(1000)) == .stay)
  #expect(advise(rows, hold: at(0)) == .consider)
  for good in [
    sample(90, 14, dbm: -48, local: 4), sample(90, 190, local: 5), sample(90, nil),
    sample(90, dbm: -60), sample(90, local: nil),
  ] {
    #expect(advise(Array(rows.prefix(3)) + [good]) == .stay)
  }
}
@Test func doNotQueueDelayedActionDuringAudioOrTraffic() {
  let rows = [0, 30, 60, 90, 120, 150].map { sample($0) }
  for busy in 1...3 {
    #expect(advise(Array(rows.prefix(4)), audioBusy: [busy]) != .consider)
    #expect(advise(Array(rows.prefix(4)), busy: [busy]) != .consider)
  }
  #expect(advise(rows, audioBusy: [2]) == .consider)
  #expect(advise([0, 30, 60, 151].map { sample($0) }) == .protect)
  #expect(!ChoicePolicy.quiet(ByteCount(10, 8), ByteCount(2, 10)))
}
private func review(
  _ ms: Double = 12, received: Int = 5, change: Bool = false, breakAt: Int = 999, through: Int = 300
) -> ChoiceReview.Result {
  let pair = QualityPair(direction, book: places())!
  var tracker = ImpactTracker()
  for t in [-90, -60, -30] { _ = tracker.observe(Link(a.name, sample(t))) }
  let receipt = tracker.switched(at: at(0), rules: direction, outcome: .changed, manual: false)!
  var audit = ChoiceReview(pair: pair, receipt: receipt)
  for t in stride(from: 0, through: through, by: 30) {
    let s = sample(t, t >= breakAt ? 180 : ms, dbm: -58, local: 4, received: received)
    let update = tracker.observe(Link(b.name, s))
    let result = audit.observe(s, key: change && t == 90 ? other : b, receipt: update)
    if result != .pending { return result }
  }
  return .pending
}
@Test func requireFiveMinutesOfImprovementOnSameRadio() {
  #expect(review() == .sustained)
  #expect(review(through: 270) == .pending)
  #expect(review(95) == .noGain)
  #expect(review(received: 3) == .noGain)
  #expect(review(change: true) == .interrupted)
  #expect(review(breakAt: 240) == .noGain)
}

@Test func timeAccountingUsesOnlyContinuousIntervals() throws {
  var p = Place(key: a, label: a.name, personal: true)
  for (index, t) in [0, 30, 60, 90, 120, 230, 260, 290].enumerated() {
    let s = sample(t, index == 3 ? nil : 20, dbm: -54, local: 3, received: index == 3 ? 0 : 5)
    p.record(
      Link(a.name, s), key: a, portal: false, continuous: index != 6, delayed: index == 2,
      opened: index == 2)
  }
  let measured = p.coverage(at(300))
  #expect(measured.seconds == 150 && measured.slow == 90 && measured.outage == 30)
  #expect(p.coverage(at(605200)).seconds == 0)
  let copy = try JSONDecoder().decode(Place.self, from: JSONEncoder().encode(p))
  #expect(copy.coverage(at(300)) == measured)
  p.clear()
  #expect(p.coverage(at(300)).seconds == 0)
}
