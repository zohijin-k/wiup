import Foundation
import Testing

@testable import WiupCore

private func ap(_ index: Int, _ name: String? = nil) -> ReconnectGrant {
  ReconnectGrant(
    name: name ?? "Wi-Fi \(index)", accessPoint: String(format: "02:00:00:00:00:%02x", index))!
}
private func when(_ seconds: Int) -> Date { Date(timeIntervalSince1970: Double(seconds)) }
private func reading(
  _ seconds: Int, ms: Double? = nil, key: ReconnectGrant = ap(1), tcp: Bool = false,
  active: Bool = true, dbm: Int = -55, packets: Int = 0
) -> Link {
  let echoes = EchoSeries("5 packets transmitted, \(packets) packets received, 0.0% packet loss")
  return Link(
    key.name,
    Sample(
      time: when(seconds), dbm: dbm, local: 3, remote: ms, active: active,
      quality: Quality(echoes: echoes, lookupMS: nil, tcpReached: tcp)))
}
private func savedPair() -> PlaceBook {
  var book = PlaceBook()
  book.save(Place(key: ap(2), label: "Phone", personal: true))
  var place = Place(key: ap(1), label: "Office", personal: true)
  place.configure(.backup, target: ap(2))
  book.save(place)
  return book
}
private func record(_ m: Int = 10, miss: Int = 0, ms: Double = 12) -> Place.Stats {
  var item = Place(key: ap(1), label: "Home", personal: true)
  for n in 0..<m {
    item.record(reading(n * 30, ms: n < miss ? nil : ms), key: ap(1), portal: false)
  }
  return item.stats(when(m * 30))
}
@Test func placeNeverCollectsUnregisteredOrCrossRadioSamples() {
  var b = savedPair()
  b.record(reading(0, ms: 5), key: nil, portal: false)
  b.record(reading(30, ms: 5), key: ap(7, ap(1).name), portal: false)
  b.record(reading(60, ms: 5, key: ap(2)), key: ap(1), portal: false)
  b.record(reading(90, ms: 5, active: false), key: ap(1), portal: false)
  #expect(b[ap(1)]?.stats(when(100)).count == 0)
  b.record(reading(120, ms: 5), key: ap(1), portal: false)
  b.record(reading(130, ms: 6), key: ap(1), portal: false)
  b.record(reading(150, ms: 100), key: ap(1), portal: true)
  let stats = b[ap(1)]?.stats(when(160))
  #expect(stats?.count == 2 && stats?.median == 5 && stats?.percent == 50)
  #expect(b[ap(2)]?.stats(when(160)).count == 0)
}
@Test func historyIsBoundedFreshAndResetLeavesGrantsIntact() throws {
  var b = savedPair()
  for n in 0..<300 { b.record(reading(n * 30, ms: 10), key: ap(1), portal: false) }
  let stats = b[ap(1)]?.stats(when(9000))
  #expect(stats?.count == 240 && stats?.recent.count == 24)
  #expect(b[ap(1)]?.stats(when(700000)).count == 0)
  let copy = try JSONDecoder().decode(PlaceBook.self, from: JSONEncoder().encode(b))
  #expect(copy == b)
  b.clearHistory()
  #expect(b[ap(1)]?.stats(when(9000)).count == 0)
  #expect(BackupPlan(b, at: ap(1))?.target == ap(2))
}
@Test func editorPreservesSamplesThatArrivedWhileOpen() {
  var b = savedPair()
  var p = b[ap(1)]!
  b.record(reading(60, ms: 5), key: ap(1), portal: false)
  p.label = "집"
  b.save(p)
  #expect(b[ap(1)]?.label == "집" && b[ap(1)]?.stats(when(60)).count == 1)
}
@Test func restrictedNamesNeverFallThroughToAnAutomaticRule() {
  var book = savedPair()
  #expect(!book.usesDefault(ap(1), name: ap(1).name))
  #expect(!book.usesDefault(ap(2), name: ap(2).name))
  #expect(!book.usesDefault(ap(8, ap(1).name), name: ap(1).name))
  #expect(book.usesDefault(ap(7), name: ap(7).name))
  book.remove(ap(2))
  #expect(book[ap(1)]?.mode == .observe && book[ap(1)]?.target == nil)
  #expect(BackupPlan(book, at: ap(1)) == nil)
}
@Test func backupsRejectCyclesOpenNetworksAndSameNameTargets() {
  var b = savedPair()
  var p = b[ap(2)]!
  p.configure(.backup, target: ap(1))
  let cycle = b.save(p)
  #expect(!cycle)
  b.save(Place(key: ap(3), label: "Open", personal: false))
  b.save(Place(key: ap(4, ap(1).name), label: "Other", personal: true))
  #expect(b.targets(for: b[ap(1)]!).map(\.key) == [ap(2)])
  #expect(b.targets(for: b[ap(3)]!).isEmpty)
  #expect(BackupPlan(b, at: ap(5, ap(1).name)) == nil)
}
@Test func newPlaceValidationAndCapacity() {
  var b = PlaceBook()
  for i in 1...25 { b.save(Place(key: ap(i), label: "Test", personal: true)) }
  #expect(b.items.count == 24 && b[ap(25)] == nil)
  b.remove(ap(1))
  b.save(Place(key: ap(1), label: "  ", personal: true))
  b.save(Place(key: ap(3, "different"), label: "Test", personal: true))
  #expect(b.items.count == 23)
}
private func backupEvents(_ rows: [Link], blocked: Int? = nil, stamp: Date? = nil) -> [Int] {
  let plan = BackupPlan(savedPair(), at: ap(1))
  var policy = BackupPolicy()
  return rows.indices.filter {
    policy.evaluate(rows[$0], plan: plan, blocked: $0 == blocked, lastAction: stamp) != nil
  }
}
@Test func meteredRecoveryNeedsFreshBaselineAndConsecutiveFailure() {
  let rows = (0...10).map { reading(30 * $0, ms: $0 == 3 ? 10 : nil) }
  #expect(backupEvents(rows) == [6])
  #expect(backupEvents(rows, blocked: 5).isEmpty)
  #expect(backupEvents(rows, stamp: when(0)).isEmpty)
  #expect(backupEvents(rows, stamp: when(-3600)) == [6])
}
@Test func neverUsesBackupOnSlowWeakOrPartialConnectivity() {
  for middle in [
    reading(60, tcp: true), reading(60, ms: 999), reading(60, active: false), reading(60, dbm: -75),
    reading(60, packets: 1), reading(60, key: ap(2)), reading(33), reading(160),
  ] {
    #expect(backupEvents([reading(0, ms: 4), reading(30), middle, reading(90)]).isEmpty)
  }
}
@Test func comparisonUsesFreshQualityWithoutRelaxingRadioRequirements() {
  func pick(_ history: [String: Place.Stats]) -> String? {
    let survey = SignalComparison(
      current: RadioReading("Source", -76, protected: true),
      saved: ["Source", "One", "Two", "Weak", "Open"],
      readings: [
        RadioReading("One", -45, protected: true), RadioReading("Two", -60, protected: true),
        RadioReading("Weak", -71, protected: true), RadioReading("Open", -35, protected: false),
      ], history: history)
    return survey.suggestion?.name
  }
  #expect(pick([:]) == "One")
  #expect(pick(["Two": record(9)]) == "One")
  #expect(pick(["One": record(miss: 2), "Two": record()]) == "Two")
  #expect(pick(["One": record(ms: 65), "Two": record(ms: 8)]) == "Two")
  #expect(
    pick(["One": record(ms: 200), "Two": record(miss: 4), "Weak": record(), "Open": record()])
      == nil)
}
@Test func portalEvidenceRequiresSpecificHTTPFeatures() {
  func probe(_ text: String) -> PortalEvidence { PortalEvidence.inspect(Data(text.utf8)) }
  #expect(probe("HTTP/1.1 302 Found\r\nLocation: http://example.invalid/\r\n\r\n") == .intercepted)
  #expect(probe("HTTP/1.0 511 Auth\r\n\r\n") == .intercepted)
  #expect(probe("HTTP/1.1 200 OK\r\n\r\n<html><form></form></html>") == .intercepted)
  #expect(probe("HTTP/1.1 200 OK\r\n\r\n<HTML><BODY>Success</BODY></HTML>") == .clear)
  #expect(probe("HTTP/1.1 503 Error\r\n\r\n<form>") == .unknown)
  #expect(probe("HTTP/1.1 302 Found\r\n\r\n") == .unknown)
  #expect(
    probe("HTTP/1.1 200 OK\r\n\r\n" + String(repeating: "x", count: 8192) + "<form>") == .unknown)
}
@Test func loginNeverCarriesAcrossAccessPointsOrObservationGaps() {
  var c = PortalCheck()
  let checks = [(0, 1), (30, 2), (60, 2), (180, 2), (210, 2)]
  let hits = checks.map { c.observe(.intercepted, key: ap($0.1), at: when($0.0)) }
  #expect(hits == [false, false, true, false, true])
  let cleared = c.observe(.clear, key: ap(2), at: when(240))
  let first = c.observe(.intercepted, key: ap(2), at: when(270))
  #expect(!cleared && !first)
}
@Test func portalSupersedesHTTPReachabilityAndReusesTheEpisode() {
  var a = Assistance()
  a.observe(reading(0, ms: 8).sample, portal: true)
  let id = a.episode
  a.observe(reading(30, ms: 8).sample, portal: true)
  #expect(a.remedy == .portal && a.episode == id && id != nil && a.remedy?.destination == .login)
  a.observe(reading(60, ms: 8).sample)
  #expect(a.remedy == nil)
}

private final class MobileAdapter: Adapter {
  var name = ap(1).name
  var nearby = true
  var refuse: String?
  var badInternet = false
  var calls: [String] = []
  func ready(_ rules: Rules) -> Bool { nearby }
  func current() -> String? { name }
  func join(_ name: String, proceed: () -> Bool) -> Bool {
    guard name != refuse, proceed() else { return false }
    calls.append(name)
    self.name = name
    return true
  }
  func verify() -> Link {
    Link(name, Sample(dbm: -55, local: 4, remote: name == ap(2).name && badInternet ? nil : 12))
  }
}
@Test func noHotspotAssociationWhenAbsentOrNoDurableReservation() throws {
  let plan = try #require(BackupPlan(savedPair(), at: ap(1)))
  let adapter = MobileAdapter()
  adapter.nearby = false
  #expect(Recovery.run(plan.rules, adapter: adapter, reserve: { true }) == .unavailable)
  adapter.nearby = true
  #expect(Recovery.run(plan.rules, adapter: adapter, reserve: { false }) == .cancelled)
  adapter.refuse = plan.target.name
  #expect(Recovery.run(plan.rules, adapter: adapter, reserve: { true }) == .cancelled)
  #expect(adapter.calls.isEmpty)
}
@Test func brokenBackupReturnsToOriginalOnlyAndReportsFailureIfItCannot() throws {
  let plan = try #require(BackupPlan(savedPair(), at: ap(1)))
  let adapter = MobileAdapter()
  adapter.badInternet = true
  #expect(Recovery.run(plan.rules, adapter: adapter, reserve: { true }) == .restored)
  #expect(adapter.calls == [plan.target.name, plan.source.name])
  adapter.refuse = plan.source.name
  #expect(Recovery.run(plan.rules, adapter: adapter, reserve: { true }) == .failed)
}
@Test func successfulBackupHasItsOwnImpactRecord() throws {
  let plan = try #require(BackupPlan(savedPair(), at: ap(1)))
  let adapter = MobileAdapter()
  let outcome = Recovery.run(plan.rules, adapter: adapter, reserve: { true })
  #expect(outcome == .changed && adapter.calls == [plan.target.name])
  var tracker = ImpactTracker()
  for n in 0...2 { _ = tracker.observe(reading(n * 30)) }
  let start = tracker.switched(
    at: when(70), rules: plan.rules, outcome: outcome, manual: false, backup: true)
  #expect(start?.origin == .backup && start?.result == .checking)
  _ = tracker.observe(reading(90, ms: 20, key: ap(2)))
  _ = tracker.observe(reading(120, ms: 20, key: ap(2)))
  let finished = tracker.observe(reading(150, ms: 20, key: ap(2)))
  #expect(finished?.origin == .backup && finished?.result == .recovered)
}

@Test func sparseLatencyAndRoundedDelayCannotPromoteANetwork() {
  var place = Place(key: ap(1), label: "A", personal: true)
  for i in 0..<10 {
    place.record(reading(i * 30, ms: i == 0 ? 4 : nil, tcp: true), key: ap(1), portal: false)
  }
  let stats = place.stats(when(300))
  #expect(stats.percent == 100 && stats.median == 4)
  #expect(!stats.reliable)
  #expect(!record(ms: 150.4).reliable)
  #expect(record(ms: 150).reliable)
}

@Test func confirmedPortalSurvivesOneMissWithoutChangingIncident() {
  var state = PortalCheck()
  let samples: [PortalEvidence] = [.intercepted, .intercepted, .unknown, .intercepted, .clear]
  let hits = samples.enumerated().map {
    state.observe($0.element, key: ap(1), at: when($0.offset * 30))
  }
  #expect(hits == [false, true, true, true, false])
}

@Test func longStayKeepsLatestPointAndExpiresOtherPlace() {
  var b = savedPair()
  b.record(reading(0, ms: 4, key: ap(2)), key: ap(2), portal: false)
  for i in 0...21000 {
    b.record(reading(i * 30, ms: i < 20761 ? 510 : 15), key: ap(1), portal: false)
  }
  let stats = b[ap(1)]?.stats(when(630000))
  #expect(stats?.count == 240 && stats?.median == 15 && stats?.recent.count == 24)
  #expect(b[ap(2)]?.stats(when(630000)).count == 0)
}

@Test func rankedAccessPointMustStillMatchAtConfirmation() {
  let source = ap(1)
  let target = ap(2)
  let survey = SignalComparison(
    current: RadioReading(source.name, -75, protected: true),
    saved: [source.name, target.name], readings: [RadioReading(target.name, -55, protected: true)],
    history: [target.name: record()], sourceKey: source, historyKeys: [target.name: target])
  #expect(survey.matchesSelection(source: source, target: target.name, radios: [target.id]))
  #expect(
    !survey.matchesSelection(source: ap(3, source.name), target: target.name, radios: [target.id]))
  #expect(!survey.matchesSelection(source: source, target: target.name, radios: [ap(3).id]))
  #expect(!survey.matchesSelection(source: source, target: target.name, radios: [target.id, nil]))
  #expect(!survey.matchesSelection(source: source, target: target.name, radios: []))
}

@Test func unconfirmedOrExpiredLoginDoesNotBlockBackup() {
  for (next, seconds) in [(ap(2), 60), (ap(1), 125)] {
    var portal = PortalCheck()
    _ = portal.observe(.intercepted, key: ap(1), at: when(0))
    _ = portal.observe(.intercepted, key: ap(1), at: when(30))
    let carried = portal.observe(.unknown, key: next, at: when(seconds))
    #expect(!carried)
  }
  var portal = PortalCheck()
  let states: [PortalEvidence] = [
    .intercepted, .unknown, .intercepted, .intercepted, .unknown, .unknown,
  ]
  let hits = states.enumerated().map {
    portal.observe($0.element, key: ap(1), at: when($0.offset * 30))
  }
  #expect(hits == [false, false, false, true, true, false])
}
