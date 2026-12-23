import Foundation
import Testing

@testable import WiupCore

private func reading(
  _ second: Double, rtt: Double? = nil, local: Double? = 4,
  dbm: Int = -55, active: Bool = true
) -> Sample {
  Sample(
    time: Date(timeIntervalSince1970: second), dbm: dbm, local: local, remote: rtt, active: active)
}

private func outage() -> Assistance {
  var state = Assistance()
  for second in [0.0, 30, 60] { state.observe(reading(second)) }
  return state
}

@Test func transientAndFilteredFailuresStayQuiet() {
  var state = Assistance()
  for i in 0...12 {
    state.observe(reading(Double(30 * i), rtt: i % 3 == 2 ? 250 : nil, dbm: -87))
    #expect(state.remedy == nil && state.episode == nil)
  }
  for t in [390.0, 420, 450] {
    state.observe(reading(t), tcpReached: true)
    #expect(state.remedy == nil && state.tcpReached)
  }
}

@Test func oneEpisodeSurvivesRelaunchAndFlapping() throws {
  let state = outage()
  let id = try #require(state.episode)
  #expect(state.remedy == .upstream)
  let data = try JSONEncoder().encode(state)
  var restored = try JSONDecoder().decode(Assistance.self, from: data)
  restored.observe(reading(90, local: nil))
  #expect(restored.remedy == .reconnect && restored.episode == id)
  restored.observe(reading(120, rtt: 9))
  #expect(restored.remedy == nil)
  for t in [150.0, 180, 210] { restored.observe(reading(t)) }
  #expect(restored.episode == id && restored.remedy == .upstream)
  for t in [240.0, 270] { restored.observe(reading(t, rtt: 9)) }
  #expect(restored.episode == nil)
  for t in [300.0, 330, 360] { restored.observe(reading(t, local: nil, dbm: -84)) }
  #expect(restored.episode != id && restored.remedy == .weak)
}

@Test func suppressionUntilRecoveryFinishes() {
  for outcome in [Outcome.changed, .restored, .retained] {
    var state = outage()
    state.observe(reading(72, rtt: 6), afterSwitch: outcome)
    #expect(state.remedy == nil)
  }
  var state = Assistance()
  state.observe(reading(0))
  state.observe(reading(30))
  state.observe(reading(41), afterSwitch: .retained)
  #expect(state.remedy == nil)
  state.observe(reading(60), accessBlocked: true)
  #expect(state.remedy == .access)
  state.observe(reading(75, active: false), afterSwitch: .failed)
  #expect(state.remedy == .restore)
  state.observe(reading(90, active: false))
  #expect(state.remedy == .restore)
  state.observe(reading(120, rtt: 6))
  #expect(state.remedy == nil)
  var failed = Assistance()
  failed.observe(reading(0, active: false), afterSwitch: .failed)
  #expect(failed.remedy == .restore)
}

@Test func rejectStaleDuplicateAndWiredObservations() {
  var state = Assistance()
  for t in [0.0, 1, 2, 30, 122, 152] { state.observe(reading(t)) }
  #expect(state.remedy == nil)
  state.observe(reading(182, active: false))
  state.observe(reading(212))
  #expect(state.remedy == nil)
  state = outage()
  #expect(state.current(at: reading(155).time) == nil)
  state.observe(reading(90), wiredPreferred: true)
  #expect(state.remedy == nil)
}

@Test func directRemediesAndQuietChecks() {
  let m = Monitor([reading(60)], now: reading(60).time)
  for remedy in Remedy.allCases {
    let status = QuickStatus(m, remedy: remedy)
    #expect(status.action == .resolve(remedy.destination))
    #expect(status.title == remedy.title && !status.hint.isEmpty)
    #expect(status.indicator == .degraded)
    #expect(QuickStatus(m, repairing: true, remedy: remedy).action == nil)
    #expect(QuickStatus(m, paused: true, remedy: remedy).action == .resume)
    #expect(!remedy.instruction.isEmpty)
  }
  #expect(QuickStatus(m, tcpReached: true).action == nil)
}

@Test func sleepOrInactiveRouteBreaksStreakButNotDeduplication() {
  var state = outage()
  let original = state.episode
  state.observe(reading(600))
  state.observe(reading(630))
  #expect(state.remedy == nil)
  state.observe(reading(660))
  #expect(state.remedy == .upstream && state.episode == original)
  state.observe(reading(680), afterSwitch: .restored)
  #expect(state.remedy == nil)
  state.observe(reading(700, active: false))
  state.observe(reading(730))
  state.observe(reading(760))
  #expect(state.remedy == nil)
  state.observe(reading(790))
  #expect(state.remedy == .upstream && state.episode == original)
}
