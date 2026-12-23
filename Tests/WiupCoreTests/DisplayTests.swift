import Foundation
import Testing

@testable import WiupCore

private func read(_ index: Int, _ ms: Double?, _ dbm: Int? = -74, active: Bool = true) -> Sample {
  Sample(
    time: Date(timeIntervalSince1970: Double(index) * 30), dbm: dbm, local: 5, remote: ms,
    active: active)
}

@Test func signalAndReachabilityAreIndependent() {
  let sample = read(0, 10)
  let m = Monitor([sample], now: sample.time)
  #expect(m.signalArcs == 1)
  #expect(Indicator.resolve(m, paused: false, repairing: false) == .normal)
  #expect(sample.health == .healthy)
}

@Test func graphUsesFifteenMinuteWindowAndLatestTiedExtreme() {
  let rows = [
    read(-1, 1000, -90), read(0, 24, -74), read(1, nil, nil), read(29, 24, -71), read(30, 12, -74),
  ]
  let net = Trend(zone: .internet, samples: rows, now: rows.last!.time)
  #expect(net.average == 20)
  #expect(net.extreme?.value == 24)
  #expect(net.extreme!.x > 0.96)
  #expect(net.ceiling == 40)
  #expect(net.segments.count == 2)
  let signal = Trend(zone: .wifi, samples: rows, now: rows.last!.time)
  #expect(signal.extreme?.x == 1)
  #expect(signal.average == -73)
  #expect(signal.floor == -80 && signal.ceiling == -60)
  let empty = Trend(zone: .wifi, samples: [], now: rows.last!.time)
  #expect(empty.average == nil && empty.extreme == nil && empty.floor < empty.ceiling)
}

@Test func relativeLatencyUsesPreviousMedianAndIgnoresMissingValues() {
  let rows = [
    read(0, 10), read(1, 10), read(2, nil), read(3, 10), read(4, 10), read(5, 80), read(6, 14.9),
    read(7, 15), read(8, 16), read(13, 99), read(14, 151),
  ]
  #expect(LatencyHistory.elevated(rows) == [rows[7].time, rows[8].time, rows[10].time])
  let tiny = (0..<5).map { read($0, 1) } + [read(5, 3), read(6, 6)]
  #expect(LatencyHistory.elevated(tiny) == [tiny[6].time])
  let reset = (0..<6).map { read($0, 10) } + [read(6, 9, active: false), read(7, 60)]
  #expect(LatencyHistory.elevated(reset).isEmpty)
}

@Test func comparisonReportsSignedDisplayedValues() {
  let a = read(0, 19.1, -73)
  let b = read(1, 10.3, -74)
  #expect(LatencyHistory.change(.wifi, from: a, to: b) == "−1 dBm")
  #expect(LatencyHistory.change(.router, from: a, to: b) == "동일")
  #expect(LatencyHistory.change(.internet, from: a, to: b) == "−9 ms")
  #expect(LatencyHistory.change(.internet, from: b, to: a) == "+9 ms")
  #expect(LatencyHistory.change(.internet, from: b, to: read(2, nil)) == "–")
}

@Test func priorityOrderOnlyChangesExplicitWirelessPair() {
  var order = Priority([.wifi, .wifi, .wired])
  #expect(order == Priority())
  order.move(0, by: -1)
  #expect(order == Priority())
  order.move(1, by: -1)
  #expect(order.wiredFirst)
  #expect(order.rules(mode: .preview, wifi: "Home", hotspot: "Phone").target == "Home")
  order.move(2, by: -1)
  let rules = order.rules(mode: .automatic, wifi: "Home", hotspot: "Phone")
  #expect(rules.source == "Home" && rules.target == "Phone")
  #expect(order.rules(mode: .monitor, wifi: "Home", hotspot: "Phone") == Rules())
  #expect(!order.rules(mode: .automatic, wifi: "Home", hotspot: "").valid)
  #expect(Priority(order.order) == order)
}

@Test func previewSetupCanWaitForPermissionButAutomaticCannot() {
  let order = Priority([.wired, .wifi, .hotspot])
  var pair = order.rules(mode: .preview, wifi: "Home 5G", hotspot: "Home")
  #expect(pair.source == "Home" && pair.target == "Home 5G")
  #expect(pair.canSave(hasCurrentName: false))
  pair.mode = .automatic
  #expect(!pair.canSave(hasCurrentName: false))
  #expect(pair.canSave(hasCurrentName: true))
  pair.source = pair.target
  #expect(!pair.canSave(hasCurrentName: true))
  pair.mode = .preview
  #expect(!pair.canSave(hasCurrentName: false))
  #expect(Rules().canSave(hasCurrentName: false))
}

@Test func savedNamePickerUsesTheSameValidationAsRules() {
  #expect(Rules.validName("우리 집 5GHz"))
  for name in ["", " ", "-flag", "Room\n", String(repeating: "가", count: 11)] {
    #expect(!Rules.validName(name))
  }
}

@Test func weakRadioDoesNotAskForActionWhileRepliesAreNormal() {
  let rows = [-75, -76, -75, -76, -77].enumerated().map { read($0.offset, 10, $0.element) }
  let m = Monitor(rows, now: rows.last!.time)
  #expect(m.repeated(.wifi))
  #expect(m.advice == .weakButResponsive && m.signalArcs == 1)
  #expect(m.alert == nil && m.statusTitle == "연결 정상")
  #expect(Indicator.resolve(m, paused: false, repairing: false) == .normal)
  #expect(rows.last?.health == .weak)
}

@Test func repeatedDelayIsRecordedWithoutRedDot() {
  func state(_ values: [Double?]) -> Monitor {
    let rows = values.enumerated().map { read($0.offset, $0.element, -76) }
    return Monitor(rows, now: rows.last!.time)
  }
  let brief = state([9, 151, 10, 11, 155])
  #expect(brief.alert == nil && brief.advice == .internetSlow)
  #expect(Indicator.resolve(brief, paused: false, repairing: false) == .normal)
  let repeated = state([151, 150, 170, 9, 160])
  #expect(repeated.alert == .internetSlow)
  #expect(Indicator.resolve(repeated, paused: false, repairing: false) == .normal)
  #expect(state([nil]).alert == .offline)
  #expect(state([190, 190, 190, 10]).alert == nil)
  #expect(state([190, 190, 190, 10]).advice == .unstable)
}

@Test func routerDelayNeedsFreshMeasurementsAndCurrentDelay() {
  func series(_ times: [Int]) -> Monitor {
    let rows = times.map { t in
      Sample(time: Date(timeIntervalSince1970: Double(t)), dbm: -78, local: 81, remote: 11)
    }
    return Monitor(rows, now: rows.last!.time)
  }
  #expect(series([0, 30, 60]).alert == .routerSlow)
  #expect(series([0, 30, 121]).alert == nil)
  let weakUnknown = Monitor([Sample(dbm: -80, local: nil, remote: 10)])
  #expect(Indicator.resolve(weakUnknown, paused: false, repairing: false) == .inactive)
}
