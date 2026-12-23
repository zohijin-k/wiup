import Foundation
import Testing

@testable import WiupCore

private let utc: Calendar = {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = TimeZone(secondsFromGMT: 0)!
  return calendar
}()
private let today = Date(timeIntervalSince1970: 86400 * 20000)
private func sample(
  _ day: Int = 0, hour: Int = 9, offset: Int = 0, dbm: Int? = -65, local: Double? = 5,
  remote: Double? = 12, active: Bool = true
) -> Sample {
  Sample(
    time: today.addingTimeInterval(Double(day * 86400 + hour * 3600 + offset)), dbm: dbm,
    local: local, remote: remote, active: active)
}
private let now = today.addingTimeInterval(12 * 3600)

@Test func weeklyReportSkipsGapsAndUsesMeasuredCounts() {
  let history = WeeklyHistory(
    [
      sample(dbm: -70, local: 80, remote: 150),
      sample(offset: 30, dbm: -71, local: 81, remote: 151),
      sample(offset: 60, dbm: nil, local: nil, remote: nil),
      sample(hour: 10, remote: nil, active: false),
    ], now: now, calendar: utc)
  let report = history.report(now: now, calendar: utc)
  #expect(report.days.count == 7)
  #expect(report.days[6].hours[10].issueRate == nil)
  #expect(report.summary.total == 3)
  #expect(report.summary.slow == 1 && report.summary.missing == 1)
  #expect(report.summary.routerSlow == 1 && report.summary.weak == 1)
  #expect(report.summary.issueRate == 2.0 / 3.0)
}

@Test func rollingSevenCalendarDaysExcludeFutureAndExpiredReadings() throws {
  var history = WeeklyHistory(
    [sample(-7), sample(-6, hour: 0), sample(), sample(hour: 13)], now: now, calendar: utc)
  #expect(history.report(now: now, calendar: utc).summary.total == 2)
  history.observe(sample(1, active: false), calendar: utc)
  let restored = try JSONDecoder().decode(WeeklyHistory.self, from: JSONEncoder().encode(history))
  #expect(restored.report(now: now.addingTimeInterval(86400), calendar: utc).summary.total == 1)
  #expect(restored.report(now: now, calendar: utc).summary.total == 1)
  #expect(restored.report(now: now.addingTimeInterval(7 * 86400), calendar: utc).summary.total == 0)
}

@Test func recurringHourNeedsDistinctDaysAndEnoughReadings() {
  func run(_ day: Int, count: Int, failures: Int) -> [Sample] {
    (0..<count).map { sample(day, offset: $0 * 30, remote: $0 < failures ? nil : 20) }
  }
  let base = run(-1, count: 30, failures: 3)
  for sparse in [
    run(0, count: 9, failures: 9), run(0, count: 31, failures: 3), run(0, count: 10, failures: 2),
  ] {
    let report = WeeklyHistory(base + sparse, now: now, calendar: utc).report(
      now: now, calendar: utc)
    #expect(report.recurring == nil)
  }
  let repeated = WeeklyHistory(base + run(0, count: 10, failures: 3), now: now, calendar: utc)
    .report(now: now, calendar: utc)
  #expect(repeated.recurring?.days == 2 && repeated.recurring?.hour == 9)
}

@Test func weeklyHistorySurvivesDetailedBufferRolloverAndRestart() throws {
  var h = WeeklyHistory()
  for index in 0..<3000 {
    h.observe(sample(-2, hour: 0, offset: index * 30), calendar: utc)
  }
  let data = try JSONEncoder().encode(h)
  #expect(data.count < 10000)
  var restored = try JSONDecoder().decode(WeeklyHistory.self, from: data)
  restored.observe(sample(), calendar: utc)
  #expect(restored.report(now: now, calendar: utc).summary.total == 3001)
  #expect(WeeklyHistory().report(now: now, calendar: utc).summary.total == 0)
}

@Test func repeatedLocalHourCountsBothDaylightSavingBuckets() throws {
  var calendar = utc
  calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
  let formatter = ISO8601DateFormatter()
  let first = try #require(formatter.date(from: "2025-11-02T05:30:00Z"))
  let end = first.addingTimeInterval(3600)
  let observations = [first, end].map { Sample(time: $0, dbm: -64, local: 3, remote: 9) }
  let report = WeeklyHistory(observations, now: end, calendar: calendar).report(
    now: end, calendar: calendar)
  #expect(report.days[6].hours[1].total == 2)
}
