import Foundation

/// A per-radio reference. No thresholds here authorize a network change.
public struct ReferenceLatency: Equatable, Sendable {
  public let count: Int
  public let median: Double?
  public let deviation: Double
  public var high: Double? { median.map { max($0 + 20, $0 * 2, $0 + 6 * deviation) } }
  public var low: Double? { median.map { max($0 + 12, $0 * 1.5, $0 + 3 * deviation) } }
  init(_ values: [Double], span: TimeInterval) {
    count = values.count
    let center = values.count >= 20 && span >= 540 ? QualitySummary.median(values) : nil
    median = center
    deviation = center.flatMap { m in QualitySummary.median(values.map { abs($0 - m) }) } ?? 0
  }
}

public struct PersonalLatency {
  public enum Change: Equatable { case opened, recovered, persistent }
  public private(set) var change: Change?
  public private(set) var exclude = false
  public private(set) var delayed = false
  public private(set) var key: ReconnectGrant?
  public private(set) var reference: ReferenceLatency?
  public private(set) var last: Date?
  private var streak = 0, returning = 0
  private var started: Date?
  public init() {}
  public mutating func observe(_ sample: Sample, place: Place?, eligible: Bool) {
    change = nil
    exclude = true
    guard let place, eligible, sample.active, sample.quality != nil, let x = sample.remote,
      (0...60000).contains(x)
    else {
      self = Self()
      exclude = true
      return
    }
    let now = sample.time
    if key != place.key { self = Self() }
    if let last {
      let dt = now.timeIntervalSince(last)
      if dt < 0 || dt > 90 {
        self = Self()
      } else if dt < 20 {
        exclude = true
        return
      }
    }
    key = place.key
    last = now
    exclude = false
    if let started, now.timeIntervalSince(started) >= 1800 {
      self = Self()
      change = .persistent
      return
    }
    let ref = reference ?? place.reference(before: now)
    guard let high = ref.high, let low = ref.low else { return }
    if delayed {
      returning = x <= low ? returning + 1 : 0
      exclude = returning == 0
      if returning >= 2 {
        self = Self()
        change = .recovered
      }
    } else if x >= high {
      reference = ref
      if started == nil { started = now }
      streak += 1
      exclude = true
      if streak == 3 {
        delayed = true
        change = .opened
      }
    } else {
      streak = 0
      reference = nil
      started = nil
    }
  }
}
