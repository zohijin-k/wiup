import Foundation
import Testing

@testable import WiupCore

struct ExperienceTests {
  let key = ReconnectGrant(name: "Desk", accessPoint: "02:34:56:78:90:10")!
  let other = ReconnectGrant(name: "Desk", accessPoint: "02:34:56:78:90:11")!
  let now = Date()
  let normal = [10, 10, 10, 10, 10]
  let gap = [10, -1, -1, 10, 10]
  func echoes(_ values: [Int]) -> EchoSeries {
    let lines = values.enumerated().compactMap { i, x in x < 0 ? nil : "icmp_seq=\(i) time=\(x) ms"
    }
    return EchoSeries(
      lines.joined(separator: "\n")
        + "\n5 packets transmitted, \(lines.count) packets received, 0.0% packet loss")!
  }
  func sample(_ n: Int, _ values: [Int], local: Double = 4) -> Sample {
    Sample(
      time: now.addingTimeInterval(Double(n) * 30), dbm: -54, local: local, remote: 10,
      quality: Quality(echoes: echoes(values), lookupMS: 4))
  }
  func load(_ down: UInt64 = 0, _ up: UInt64 = 0) -> BurstLoad? {
    BurstLoad(before: ByteCount(0, 0), after: ByteCount(down, up), seconds: 1)
  }
  func baseline() -> Experience {
    var e = Experience()
    for n in 0..<5 { e.observe(sample(n, normal), key: key, load: load(), eligible: true) }
    return e
  }
  @Test func onlyBoundedLossCountsAsGap() {
    #expect(echoes(gap).gap == 2)
    #expect(echoes([-1, 10, 10, 10, -1]).gap == 0)
    #expect(echoes([11, 12, 90, 3, -1]).medianMS == 11.5)
    #expect(echoes([11, 12, 90, 3, -1]).peakMS == 90)
    #expect(echoes([-1, -1, -1, -1, -1]).medianMS == nil)
    #expect(EchoSeries("5 packets transmitted, 4 packets received")?.peakMS == nil)
  }
  @Test func boundedCounterInterval() {
    #expect(load(1_249_999, 249999)?.direction == nil)
    #expect(load(1_250_000, 250000)?.direction == .both)
    #expect(BurstLoad(before: ByteCount(500, 600), after: ByteCount(0, 650), seconds: 1) == nil)
    #expect(BurstLoad(before: ByteCount(0, 0), after: ByteCount(0, 650), seconds: 6) == nil)
    #expect(BurstLoad(before: nil, after: ByteCount(0, 650), seconds: 1) == nil)
  }
  @Test func transferRequiresRepeatAndBaseline() {
    for (traffic, expected) in [
      (load(0, 300000), Experience.Finding.upload), (load(1_300_000), .download),
      (load(1_300_000, 300000), .both),
    ] {
      var e = baseline()
      #expect(e.idleMedian == 10)
      for n in 5...7 {
        e.observe(sample(n, [35, 35, 35, 35, 35]), key: key, load: traffic, eligible: true)
        #expect(e.opened == (n == 6 ? expected : nil))
        #expect(e.finding == (n >= 6 ? expected : nil))
      }
      #expect(e.transferMedian == 35)
      #expect(e.evidence?.contains("35 ms") == true)
    }
  }
  @Test func noCorrelationWithoutReferenceOrLocalResponse() {
    for nCase in 0...4 {
      var e = nCase == 0 ? Experience() : baseline()
      for n in 5...7 {
        let s = sample(
          n, Array(repeating: nCase == 1 ? 34 : 100, count: 5), local: nCase == 2 ? 81 : 3)
        e.observe(
          s, key: key, load: nCase == 3 ? nil : nCase == 4 ? load() : load(0, 300000),
          eligible: true)
        #expect(e.finding == nil)
      }
    }
  }
  @Test func oneEventUntilRecovery() {
    var e = Experience()
    for n in 0...8 {
      e.observe(
        sample(n, [1, 5, 6].contains(n) ? normal : gap), key: key, load: nil, eligible: true)
      #expect(e.opened == ([2, 8].contains(n) ? .gaps : nil))
    }
    #expect(e.longestGap == 2)
    #expect(e.missed == 12)
  }
  @Test func jitterAndAllMissing() {
    var e = Experience()
    for n in 0...1 {
      e.observe(sample(n, [10, 11, 150, 10, 10]), key: key, load: nil, eligible: true)
    }
    #expect(e.finding == .variation)
    #expect(e.peak == 150)
    e.observe(sample(2, [-1, -1, -1, -1, -1]), key: key, load: nil, eligible: true)
    #expect(e.count == 0)
    #expect(e.finding == nil)
  }
  @Test func noMixingAcrossSessions() {
    var e = baseline()
    e.observe(sample(4, gap), key: key, load: nil, eligible: true)
    #expect(e.count == 5)
    e.observe(sample(5, gap), key: other, load: nil, eligible: true)
    #expect(e.count == 1)
    e.observe(sample(9, gap), key: other, load: nil, eligible: true)
    #expect(e.finding == nil)
    e.observe(sample(10, normal), key: other, load: nil, eligible: false)
    #expect(e.count == 0)
    e.observe(sample(11, normal), key: nil, load: nil, eligible: true)
    #expect(e.key == nil)
    for n in 12...24 { e.observe(sample(n, normal), key: key, load: load(), eligible: true) }
    #expect(e.count == 11)
  }
  @Test func oldJournalFields() throws {
    let decoder = JSONDecoder()
    let legacy = try decoder.decode(Speed.self, from: Data(#"{"down":91,"up":50,"time":2}"#.utf8))
    #expect(legacy.rpm == nil)
    let e = try decoder.decode(
      EchoSeries.self, from: Data(#"{"sent":5,"received":5,"variation":12,"pairs":4}"#.utf8))
    #expect(e.peakMS == nil && e.jitter == 3)
  }
  @Test func parseManualMeasurement() throws {
    let raw = Data(
      #"{"dl_throughput":71000000,"ul_throughput":8200000,"responsiveness":453,"il_h2_req_resp":[15,20,25],"lud_foreign_h2_req_resp":100,"interface_name":"en0"}"#
        .utf8)
    let speed = try #require(Parsing.speed(raw, interface: "en0"))
    #expect(speed.up == 8.2 && speed.down == 71)
    #expect(speed.rpm == 453 && speed.idleHTTP == 20)
    #expect(SpeedComparison(speed, previous: []).loadedDelay)
    #expect(Parsing.speed(raw, interface: "en1") == nil)
    #expect(Parsing.speed(Data(#"{"dl_throughput":true,"ul_throughput":10}"#.utf8)) == nil)
    #expect(
      Parsing.speed(Data(#"{"dl_throughput":10,"ul_throughput":10,"error_code":1}"#.utf8)) == nil)
    let partial = try #require(
      Parsing.speed(
        Data(
          #"{"dl_throughput":10,"ul_throughput":20,"responsiveness":false,"base_rtt":1,"lud_foreign_h2_req_resp":150}"#
            .utf8)))
    #expect(partial.rpm == nil && !SpeedComparison(partial, previous: []).loadedDelay)
  }
  @Test func placeHistoryIsLocalAndBounded() throws {
    var book = PlaceBook()
    book.save(Place(key: key, label: "First", personal: true))
    book.save(Place(key: other, label: "Other", personal: true))
    let latest = Speed(time: now, down: 70, up: 7)
    for i in (1...9).reversed() {
      book.recordTest(
        Speed(time: now.addingTimeInterval(Double(-i) * 60), down: 90, up: 10), key: key)
    }
    book.recordTest(latest, key: key)
    book.recordTest(latest, key: nil)
    let restored = try JSONDecoder().decode(PlaceBook.self, from: JSONEncoder().encode(book))
    let place = try #require(restored[key])
    let report = place.comparison(for: latest)
    #expect(restored[other]?.latestTest == nil)
    #expect(report.count == 5 && report.slowerUp && !report.slowerDown)
    #expect(place.latestTest == latest)
    book.clearHistory()
    #expect(book[key]?.latestTest == nil && book.items.count == 2)
  }
  @Test func referenceExcludesExpiredAndFutureTests() {
    let current = Speed(time: now, down: 20, up: 20)
    let previous = [-604801, -604800, -1, 0, 3].map {
      Speed(time: now.addingTimeInterval(Double($0)), down: 100, up: 100)
    }
    let report = SpeedComparison(current, previous: previous)
    #expect(report.count == 2 && report.headline == nil)
  }
  @Test func existingMenuPriorityAndNoNewActions() {
    let m = Monitor([sample(0, normal)], now: now)
    let status = QuickStatus(m, experience: .upload)
    #expect(status.action == nil && status.title == Experience.Finding.upload.title)
    #expect(QuickStatus(m, paused: true, experience: .upload).action == .resume)
    #expect(QuickStatus(m, remedy: .portal, experience: .upload).title == Remedy.portal.title)
  }
}
