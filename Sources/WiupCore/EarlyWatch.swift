import Foundation

/// A short, local trend. Never authorizes a switch, a scan or an alert.
public struct EarlyWatch {
  public enum Kind: Equatable {
    case signal, latency
    public var title: String {
      self == .signal ? "신호가 약해지고 있어요" : "응답 시간이 늘고 있어요"
    }
  }
  public struct Signal: Equatable {
    public let kind: Kind
    public let from: Int
    public let to: Int
    public var detail: String {
      let unit = kind == .signal ? "dBm" : "ms"
      return "최근 5회 \(from) → \(to) \(unit) · 지금은 그대로 쓰세요. 다음 변화를 살필게요."
    }
  }
  private var rows = [Sample]()
  public private(set) var key: ReconnectGrant?
  public private(set) var signal: Signal?
  public var time: Date? { rows.last?.time }
  public init() {}

  public mutating func observe(
    _ s: Sample, key: ReconnectGrant?, eligible: Bool,
    reference: @autoclosure () -> ReferenceLatency?
  ) {
    guard eligible, let key, s.active, let local = s.local, (0...80).contains(local),
      let remote = s.remote, (0...150).contains(remote), let dbm = s.dbm,
      (-75 ... -1).contains(dbm), let echoes = s.quality?.echoes,
      echoes.received == 5, let median = echoes.medianMS, (0...150).contains(median),
      let jitter = echoes.jitter, jitter < 30
    else {
      self = Self()
      return
    }
    if self.key != key { self = Self() }
    if let time {
      let dt = s.time.timeIntervalSince(time)
      if dt < 0 || dt > 60 { self = Self() } else if dt < 20 { return }
    }
    self.key = key
    rows = Array((rows + [s]).suffix(5))
    signal = nil
    guard rows.count == 5, let first = rows.first, s.time.timeIntervalSince(first.time) <= 180
    else { return }
    // A single change followed by a plateau is not a trend.
    func rising(_ values: [Double], step: Double) -> Bool {
      let changes = zip(values, values.dropFirst()).map { $1 - $0 }
      return changes.filter { $0 >= step }.count >= 3 && changes.allSatisfy { $0 >= -step }
        && (changes.last ?? 0) >= step
    }
    let levels = rows.compactMap(\.dbm).map { -Double($0) }
    if let db = first.dbm, db - dbm >= 10, dbm <= -68, rising(levels, step: 2),
      let start = first.local, local >= max(12, start + 8)
    {
      signal = Signal(kind: .signal, from: db, to: dbm)
      return
    }
    let medians = rows.compactMap { $0.quality?.echoes?.medianMS }
    guard rising(medians, step: 3), let start = medians.first, let reference = reference(),
      let high = reference.high, let usual = reference.median,
      start <= (reference.low ?? usual), median >= max(start + 15, usual + 12, high * 0.75),
      median < high, remote >= usual + 8
    else { return }
    signal = Signal(kind: .latency, from: Int(start.rounded()), to: Int(median.rounded()))
  }
}
