import Foundation

/// Continuous spans in a fixed time window. Missing readings and pauses are gaps.
public struct Trend {
  public struct Point {
    public let x: Double
    public let value: Double
  }
  public let segments: [[Point]]
  public let floor: Double
  public let ceiling: Double
  public let average: Double?
  public let extreme: Point?

  public init(zone: Zone, samples: [Sample], now: Date) {
    var spans = [[Point]]()
    var previous: Date?
    var values = [Double]()
    for sample in samples.reversed() {
      let age = now.timeIntervalSince(sample.time)
      if age > 900 { break }
      guard age >= 0, let value = zone.value(sample) else {
        previous = nil
        continue
      }
      if previous.map({ $0.timeIntervalSince(sample.time) > 55 }) ?? true { spans.append([]) }
      spans[spans.count - 1].append(Point(x: 1 - age / 900, value: value))
      values.append(value)
      previous = sample.time
    }
    segments = spans
    average = values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    let smallest = values.min() ?? -75
    let largest = values.max() ?? -65
    extreme = spans.joined().first { $0.value == (zone == .wifi ? smallest : largest) }
    if zone == .wifi {
      let center = ((smallest + largest) / 20).rounded() * 10
      floor = min(center - 10, ((smallest - 1) / 10).rounded(.down) * 10)
      ceiling = max(center + 10, ((largest + 1) / 10).rounded(.up) * 10)
    } else {
      floor = 0
      let step = largest > 100 ? 50.0 : 20.0
      ceiling = max(step, (largest * 1.10 / step).rounded(.up) * step)
    }
  }
}

/// Compare each response with earlier observations only. This is an annotation,
/// not an outage, alert, or request to change networks.
public enum LatencyHistory {
  public static func elevated(_ samples: [Sample]) -> Set<Date> {
    var dates = Set<Date>()
    var window = [(time: Date, ms: Double)]()
    var previous: Date?
    for sample in samples {
      if !sample.active || previous.map({ sample.time.timeIntervalSince($0) > 90 }) == true {
        window.removeAll(keepingCapacity: true)
      }
      previous = sample.time
      window.removeAll { sample.time.timeIntervalSince($0.time) > 900 }
      guard sample.active, let ms = sample.remote else { continue }
      defer { window.append((sample.time, ms)) }
      if Zone.internet.rate(ms) == .caution {
        dates.insert(sample.time)
        continue
      }
      guard window.count >= 5 else { continue }
      let sorted = window.map(\.ms).sorted()
      let median = (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
      if ms >= max(median + 5, median * 1.5) { dates.insert(sample.time) }
    }
    return dates
  }

  public static func change(_ zone: Zone, from first: Sample, to last: Sample) -> String {
    guard let a = zone.value(first), let b = zone.value(last) else { return "–" }
    let delta = Int(b.rounded()) - Int(a.rounded())
    if delta == 0 { return "동일" }
    return (delta < 0 ? "−" : "+") + "\(abs(delta)) " + zone.unit
  }
}
