import Foundation
import Testing

@testable import WiupCore

private func sample(_ ms: Double?, dbm: Int = -56, local: Double = 4) -> Sample {
  Sample(dbm: dbm, local: local, remote: ms)
}

@Test func quietWhenResponsiveEvenWithWeakSignal() {
  let strong = QuickStatus(Monitor([sample(9)]))
  let weak = QuickStatus(Monitor([sample(12, dbm: -77)]))
  #expect(strong.action == nil && weak.action == nil)
  #expect(strong.title == weak.title && weak.indicator == .normal)
  #expect(weak.hint.contains("약해"))
  #expect(QuickStatus(Monitor([sample(195)])).action == nil)
}

@Test func automaticChecksDoNotRequireManualIntervention() {
  let offline = Monitor([sample(nil)])
  #expect(QuickStatus(offline).action == nil)
  #expect(QuickStatus(offline, paused: true).action == .resume)
  #expect(QuickStatus(offline, repairing: true).action == nil)
  #expect(QuickStatus(offline, checking: true).action == nil)
  #expect(QuickStatus(Monitor([sample(170), sample(190), sample(220)])).action == nil)
  #expect(QuickStatus(Monitor((0..<3).map { _ in sample(6, local: 100) })).action == nil)
  #expect(QuickStatus(Monitor([])).action == nil)
}

@Test func manualFeedbackDoesNotOverrideAutomaticState() {
  let offline = Monitor([sample(nil)])
  #expect(QuickStatus(offline, manual: sample(12)).indicator == .normal)
  #expect(QuickStatus(offline, manual: sample(nil)).action == .compare)
  #expect(QuickStatus(offline, manual: sample(160)).action == .compare)
  #expect(QuickStatus(offline, manual: sample(12), checking: true).action == nil)
  #expect(QuickStatus(offline).indicator == .normal)
}
