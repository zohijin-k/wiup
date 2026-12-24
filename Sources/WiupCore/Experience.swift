import Foundation

/// Bytes transferred during the existing echo probe only. Never persisted.
public struct BurstLoad: Sendable {
  public enum Direction: Sendable { case upload, download, both }
  public let down: Double
  public let up: Double
  public var direction: Direction? {
    switch (up >= 2, down >= 10) {
    case (true, true): return .both
    case (true, false): return .upload
    case (false, true): return .download
    default: return nil
    }
  }
  public init?(before: ByteCount?, after: ByteCount?, seconds: Double) {
    guard let before, let after, (0.75...5).contains(seconds),
      after.up >= before.up, after.down >= before.down
    else { return nil }
    up = Double(after.up - before.up) * 8 / seconds / 1e6
    down = Double(after.down - before.down) * 8 / seconds / 1e6
  }
}

/// Descriptive only. Never participates in a switch, outage or notification decision.
public struct Experience {
  public enum Finding: Equatable, Sendable {
    case upload, download, both, gaps, variation
    public var title: String {
      switch self {
      case .upload: return "보내는 동안 응답 지연"
      case .download: return "받는 동안 응답 지연"
      case .both: return "전송 중 응답 지연"
      case .gaps: return "응답이 간헐적으로 빠져요"
      case .variation: return "응답 시간이 불규칙해요"
      }
    }
    public var hint: String {
      switch self {
      case .upload: return "사진 백업이나 파일 전송을 잠시 멈춰 보세요."
      case .download: return "큰 파일을 받는 중이라면 잠시 멈춰 보세요."
      case .both: return "동기화나 큰 파일 전송을 잠시 멈춰 보세요."
      case .gaps: return "끊김이 느껴지면 다른 Wi-Fi와 비교해 보세요."
      case .variation: return "영상이 멈춘다면 화질을 한 단계 낮춰 보세요."
      }
    }
    public var isTransfer: Bool { self == .upload || self == .download || self == .both }
  }
  private struct Observation {
    let at: Date
    let ms: Double?
    let gap: Int
    let finding: Finding?
    let missed: Int
    let peak: Double?
    let idle: Bool
  }
  private var rows = [Observation]()
  public private(set) var key: ReconnectGrant?
  public private(set) var finding: Finding?
  public private(set) var opened: Finding?
  private var episode: Finding?
  private var normalCount = 0
  public init() {}
  public var time: Date? { rows.last?.at }
  public var count: Int { rows.count }
  public var missed: Int { rows.reduce(0) { $0 + $1.missed } }
  public var longestGap: Int { rows.map(\.gap).max() ?? 0 }
  public var peak: Double? { rows.compactMap(\.peak).max() }
  public var idleMedian: Double? {
    let values = rows.filter(\.idle).compactMap(\.ms)
    return values.count >= 5 ? QualitySummary.median(values) : nil
  }
  public var transferMedian: Double? {
    guard let finding, finding.isTransfer else { return nil }
    return QualitySummary.median(rows.suffix(3).filter { $0.finding == finding }.compactMap(\.ms))
  }
  public var evidence: String? {
    guard let finding else { return nil }
    if let idle = idleMedian, let loaded = transferMedian {
      return "전송량이 적을 때 \(Int(idle.rounded())) ms · 전송 중 \(Int(loaded.rounded())) ms"
    }
    switch finding {
    case .gaps: return "최근 \(count)회 검사에서 응답 \(missed)개 누락"
    case .variation: return "최근 검사에서 응답 시간 변동이 반복됐어요."
    default: return "전송 중 느린 응답이 반복됐어요."
    }
  }

  public mutating func observe(
    _ s: Sample, key: ReconnectGrant?, load: BurstLoad?, eligible: Bool, routerSilent: Bool = false
  ) {
    opened = nil
    guard eligible, let key, s.active, s.remote != nil, let echoes = s.quality?.echoes,
      echoes.sent == 5, echoes.received > 0
    else {
      self = Self()
      return
    }
    if self.key != key { self = Self() }
    if let time {
      let dt = s.time.timeIntervalSince(time)
      if dt < 0 || dt > 90 { self = Self() } else if dt < 20 { return }
    }
    self.key = key
    rows.removeAll { s.time.timeIntervalSince($0.at) > 300 }
    let median = echoes.medianMS
    let localOK = s.local.map { $0 <= 80 } ?? routerSilent
    let missed = echoes.sent - echoes.received
    let varies =
      (echoes.jitter ?? 0) >= 30
      || (echoes.peakMS ?? 0) >= max(100, (median ?? 0) + 80) && median != nil
    let direction = load?.direction
    let detected: Finding?
    if localOK, let direction, let idle = idleMedian, let median, echoes.received >= 3,
      median >= max(idle * 2, idle + 25)
    {
      switch direction {
      case .upload: detected = .upload
      case .download: detected = .download
      case .both: detected = .both
      }
    } else if missed > 0 {
      detected = .gaps
    } else if varies {
      detected = .variation
    } else {
      detected = nil
    }
    let idle =
      localOK && load != nil && direction == nil && missed == 0 && !varies && (median ?? 151) <= 150
    rows.append(
      Observation(
        at: s.time, ms: median, gap: echoes.gap ?? 0, finding: detected, missed: missed,
        peak: echoes.peakMS, idle: idle))
    finding = nil
    if let detected, rows.suffix(3).filter({ $0.finding == detected }).count >= 2 {
      finding = detected
      if episode != detected {
        opened = detected
        episode = detected
      }
    }
    normalCount = detected == nil ? normalCount + 1 : 0
    if normalCount >= 2 { episode = nil }
  }
}
