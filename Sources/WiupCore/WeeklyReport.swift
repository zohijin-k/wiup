import Foundation

/// Counts are per observation, never inferred minutes of downtime.
public struct QualityCounts: Codable, Equatable {
  public private(set) var total = 0
  public private(set) var slow = 0
  public private(set) var missing = 0
  public private(set) var routerSlow = 0
  public private(set) var weak = 0
  public var issues: Int { slow + missing }
  public var issueRate: Double? { total == 0 ? nil : Double(issues) / Double(total) }
  public init() {}

  fileprivate mutating func record(_ sample: Sample) {
    total += 1
    if sample.remote == nil {
      missing += 1
    } else if Zone.internet.lamp(sample) == .caution {
      slow += 1
    }
    if Zone.router.lamp(sample) == .caution { routerSlow += 1 }
    if let dbm = sample.dbm, dbm < -70 { weak += 1 }
  }
  fileprivate mutating func add(_ other: QualityCounts) {
    total += other.total
    slow += other.slow
    missing += other.missing
    routerSlow += other.routerSlow
    weak += other.weak
  }
}

/// Keep only hour-level counts beyond the detailed sample buffer.
public struct WeeklyHistory: Codable {
  private struct Bucket: Codable {
    let start: Date
    var counts = QualityCounts()
  }
  private var buckets: [Bucket] = []

  public init(_ samples: [Sample] = [], now: Date = Date(), calendar: Calendar = .current) {
    let first = Self.cutoff(now, calendar)
    for sample in samples where sample.time >= first && sample.time <= now {
      append(sample, calendar: calendar)
    }
  }

  private static func cutoff(_ now: Date, _ calendar: Calendar) -> Date {
    let today = calendar.startOfDay(for: now)
    return calendar.date(byAdding: .day, value: -6, to: today) ?? today
  }

  private mutating func append(_ sample: Sample, calendar: Calendar) {
    guard sample.active, let start = calendar.dateInterval(of: .hour, for: sample.time)?.start
    else { return }
    if let index = buckets.lastIndex(where: { $0.start == start }) {
      buckets[index].counts.record(sample)
    } else {
      var bucket = Bucket(start: start)
      bucket.counts.record(sample)
      buckets.append(bucket)
    }
  }

  public mutating func observe(_ sample: Sample, calendar: Calendar = .current) {
    let first = Self.cutoff(sample.time, calendar)
    buckets.removeAll { $0.start < first || $0.start > sample.time }
    append(sample, calendar: calendar)
  }

  public func report(now: Date = Date(), calendar: Calendar = .current) -> WeeklyReport {
    let today = calendar.startOfDay(for: now)
    var days = (-6...0).compactMap { offset in
      calendar.date(byAdding: .day, value: offset, to: today).map { WeeklyReport.Day(date: $0) }
    }
    for bucket in buckets where bucket.start <= now {
      let day = calendar.startOfDay(for: bucket.start)
      guard let index = days.firstIndex(where: { $0.date == day }) else { continue }
      let hour = calendar.component(.hour, from: bucket.start)
      days[index].hours[hour].add(bucket.counts)
    }
    return WeeklyReport(days: days)
  }
}

public struct WeeklyReport {
  public struct Day {
    public let date: Date
    public fileprivate(set) var hours = Array(repeating: QualityCounts(), count: 24)
  }
  public let days: [Day]
  public var summary: QualityCounts {
    days.reduce(into: QualityCounts()) { result, day in
      for counts in day.hours { result.add(counts) }
    }
  }

  /// A single noisy hour or sparse sampling cannot establish a daily pattern.
  public var recurring: (hour: Int, days: Int)? {
    var best: (hour: Int, days: Int)?
    for hour in 0..<24 {
      let count = days.filter { day in
        let c = day.hours[hour]
        return c.total >= 10 && c.issues >= 3 && (c.issueRate ?? 0) >= 0.1
      }.count
      if count >= 2 && count > (best?.days ?? 0) { best = (hour, count) }
    }
    return best
  }
}
