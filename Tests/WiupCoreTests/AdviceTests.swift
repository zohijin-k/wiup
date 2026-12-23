import Foundation
import Testing

@testable import WiupCore

private let now = Date(timeIntervalSince1970: 5000)
private func reading(_ dbm: Int? = -73, _ local: Double? = 4, _ remote: Double? = 10) -> Sample {
  Sample(time: now, dbm: dbm, local: local, remote: remote)
}

@Test func adviceSeparatesSignalAndResponse() {
  #expect(Monitor([reading()], now: now).advice == .weakButResponsive)
  #expect(Monitor([reading(-60)], now: now).advice == .stable)
  #expect(Monitor([reading(-74, 100)], now: now).advice == .routerSlow)
  #expect(Monitor([reading(-74, 4, 190)], now: now).advice == .internetSlow)
  #expect(Monitor([reading(-74, 4, nil)], now: now).advice == .offline)
  #expect(Monitor([reading(nil)], now: now).advice == .missingSignal)
  #expect(Monitor([reading(-74, nil)], now: now).advice == .missingRouter)
  #expect(Monitor([reading()], now: now, paused: true).advice == .waiting)
  #expect(Monitor([reading()], now: now.addingTimeInterval(91)).advice == .waiting)
  #expect(
    Monitor([reading(-74, 4, nil), reading(-74, 4, 220), reading()], now: now).advice == .unstable)
}

private func survey(_ readings: [RadioReading], secure: Bool = true) -> SignalComparison {
  SignalComparison(
    current: RadioReading("Current", -74, protected: secure),
    saved: ["Current", "One", "Two", "Mixed", "Open", "-invalid"], readings: readings, time: now)
}

@Test func comparisonOnlyOffersKnownProtectedAlternatives() {
  let result = survey([
    RadioReading("Current", -50, protected: true), RadioReading("Other", -40, protected: true),
    RadioReading("Mixed", -58, protected: true), RadioReading("Mixed", -68, protected: false),
    RadioReading("Open", -54, protected: false), RadioReading("-invalid", -53, protected: true),
    RadioReading("One", -59, protected: true), RadioReading("Two", -48, protected: true),
    RadioReading("Two", -60, protected: true), RadioReading("One", 0, protected: true),
  ])
  #expect(result.alternatives.map(\.name) == ["Two", "One"])
  #expect(result.suggestion?.dbm == -48)
  #expect(survey(result.alternatives, secure: false).suggestion == nil)
  #expect(survey([]).suggestion == nil)
}

@Test func signalGainAndMinimumStrengthAreBothRequired() {
  #expect(survey([RadioReading("One", -69, protected: true)]).suggestion == nil)
  #expect(survey([RadioReading("One", -68, protected: true)]).suggestion?.name == "One")
  let poor = SignalComparison(
    current: RadioReading("Home", -85, protected: true), saved: ["Home", "Other"],
    readings: [RadioReading("Other", -73, protected: true)])
  #expect(poor.suggestion == nil)
}

@Test func onlyFreshConfirmedRecommendationCanBecomeOneTimeRules() {
  let result = survey([
    RadioReading("One", -60, protected: true), RadioReading("Two", -68, protected: true),
  ])
  #expect(result.oneTimeRules(confirmedTarget: "Two", now: now, lastAction: nil) == nil)
  #expect(
    result.oneTimeRules(confirmedTarget: "One", now: now.addingTimeInterval(61), lastAction: nil)
      == nil)
  #expect(
    result.oneTimeRules(confirmedTarget: "One", now: now, lastAction: now.addingTimeInterval(-59))
      == nil)
  let rule = result.oneTimeRules(
    confirmedTarget: "One", now: now, lastAction: now.addingTimeInterval(-3600))
  #expect(rule?.source == "Current" && rule?.target == "One" && rule?.mode == .automatic)
}
