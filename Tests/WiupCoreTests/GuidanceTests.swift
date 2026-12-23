import Foundation
import Testing

@testable import WiupCore

private let studio = ReconnectGrant(name: "Studio", accessPoint: "02:00:00:00:01:11")!
private let cafe = ReconnectGrant(name: "Cafe", accessPoint: "02:00:00:00:01:12")!
private func plan(
  _ book: PlaceBook = PlaceBook(), key: ReconnectGrant? = studio, grant: ReconnectGrant? = nil,
  rules: Rules = Rules(), signal: Int? = -60, local: Double? = 3, personal: Bool = true,
  wired: Bool? = false, login: Bool = false
) -> Setup? {
  Setup(
    key: key, personal: personal, wired: wired,
    sample: Sample(dbm: signal, local: local, remote: 15), rules: rules, book: book, grant: grant,
    loginPending: login)
}
@Test func verifiesSameAssociationBeforeRegistering() throws {
  let p = try #require(plan())
  #expect(p.choice == .reconnect)
  #expect(p.registration(in: PlaceBook(), current: cafe, verified: studio) == nil)
  #expect(p.registration(in: PlaceBook(), current: studio, verified: nil) == nil)
  let next = try #require(p.registration(in: PlaceBook(), current: studio, verified: studio))
  #expect(next[studio]?.mode == .standard)
  #expect(plan(next) == nil)
  #expect(plan(key: nil) == nil)
  #expect(p.registration(in: next, current: studio, verified: studio) == nil)
}
@Test func recommendationsProtectPriorChoices() {
  var rules = Rules()
  rules.mode = .automatic
  rules.source = studio.name
  rules.target = cafe.name
  #expect(plan(rules: rules)?.choice == .keep)
  rules.mode = .preview
  #expect(plan(rules: rules)?.choice == .keep)
  for p in [
    plan(grant: cafe), plan(grant: studio), plan(signal: -71), plan(signal: nil), plan(local: nil),
    plan(local: 91), plan(wired: true), plan(wired: nil),
  ] {
    #expect(p?.choice == .keep)
  }
}
@Test func publicAndRestrictedPlacesRemainReadOnly() {
  var b = PlaceBook()
  let other = ReconnectGrant(name: studio.name, accessPoint: cafe.id)!
  var p = Place(key: other, label: "Second", personal: false)
  p.configure(.observe)
  b.save(p)
  for proposal in [plan(b), plan(personal: false), plan(login: true)] {
    #expect(proposal?.choice == .watch)
    #expect(
      proposal?.registration(in: b, current: studio, verified: nil)?[studio]?.mode == .observe)
  }
  for index in 1...23 {
    let k = ReconnectGrant(
      name: "Wi-Fi", accessPoint: String(format: "02:01:02:03:04:%02x", index))!
    b.save(Place(key: k, label: k.name, personal: true))
  }
  #expect(plan(b) == nil)
}

private func slowSamples(_ dbm: Int = -58, local: Double? = 2, remote: Double? = 209) -> Monitor {
  let now = Date()
  return Monitor(
    [30, 0].map {
      Sample(time: now.addingTimeInterval(-Double($0)), dbm: dbm, local: local, remote: remote)
    }, now: now)
}
@Test func distinguishRadioFromExternalDelay() {
  #expect(Slowdown.detect(slowSamples(-80, local: 120)) == .signal)
  #expect(Slowdown.detect(slowSamples(-80, remote: 15)) == nil)
  #expect(Slowdown.detect(slowSamples(local: nil)) == nil)
  #expect(Slowdown.detect(slowSamples(remote: nil)) == nil)
  #expect(Slowdown.detect(slowSamples()) == .upstream)
  #expect(Slowdown.detect(slowSamples(), home: .download) == .homeDownload)
  #expect(Slowdown.detect(slowSamples(), mac: .upload, home: .upload) == .macUpload)
  #expect(Slowdown.detect(Monitor([Sample(dbm: -48, local: 2, remote: 172)])) == nil)
  #expect(
    QuickStatus(slowSamples(), remedy: .portal, slowdown: .macUpload).title == Remedy.portal.title)
}
@Test func onlyUseFreshMatchingSurvey() throws {
  let now = Date()
  let survey = try #require(
    ChannelSurvey(
      band: .high, channel: 44, supported: [36, 149], others: [.init(36, -49)], time: now))
  let near = slowSamples(local: 130)
  #expect(
    Slowdown.detect(near, survey: survey, band: "5 GHz", channel: 44, now: now) == .channel(149))
  #expect(Slowdown.detect(near, survey: survey, band: "5 GHz", channel: 36, now: now) == .local)
  #expect(
    Slowdown.detect(
      near, survey: survey, band: "5 GHz", channel: 44, now: now.addingTimeInterval(301)) == .local)
  #expect(
    Slowdown.detect(slowSamples(), survey: survey, band: "5 GHz", channel: 44, now: now)
      == .upstream)
}
@Test func macUsageRequiresBaselineAndSameRadio() {
  var trend = MacTrafficTrend()
  let now = Date()
  func observe(_ i: Int, _ key: ReconnectGrant? = studio, _ bytes: UInt64? = nil) {
    let s = Sample(
      time: now.addingTimeInterval(Double(i * 30)), dbm: -53, local: 4, remote: i < 6 ? 13 : 196)
    trend.observe(s, key: key, bytes: ByteCount(0, bytes ?? UInt64(max(0, i - 5) * 10_000_000)))
  }
  for i in 0...6 { observe(i) }
  #expect(trend.hint == nil)
  observe(7)
  #expect(trend.hint == .upload)
  var gap = trend
  gap.observe(
    Sample(time: now.addingTimeInterval(600), dbm: -52, local: 3, remote: 196), key: studio,
    bytes: ByteCount(0, 90_000_000))
  #expect(gap.hint == nil)
  observe(8, cafe)
  observe(9, cafe)
  #expect(trend.hint == nil)
  observe(10, cafe, 0)
  #expect(trend.hint == nil)
}
