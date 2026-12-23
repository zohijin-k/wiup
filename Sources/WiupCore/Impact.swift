import Foundation

/// A comparison is descriptive. A successful association alone doesn't prove a repair.
public struct Impact: Identifiable, Codable, Equatable, Sendable {
  public enum Origin: String, Codable, Sendable {
    case automatic, manual, unassisted, reconnect, backup
    public var title: String {
      switch self {
      case .automatic: return "자동 전환"
      case .backup: return "비상 연결"
      case .reconnect: return "같은 Wi-Fi 재연결"
      case .manual: return "이번만 전환"
      case .unassisted: return "전환 없이 회복"
      }
    }
  }
  public enum Result: String, Codable, Sendable {
    case checking, recovered, lower, higher, similar, connected, unstable, rollback, retained,
      failed, interrupted
    public var title: String {
      switch self {
      case .checking: return "연결 확인 중"
      case .recovered: return "응답 회복"
      case .lower: return "응답 시간 감소"
      case .higher: return "응답 시간 증가"
      case .similar: return "응답 시간 비슷함"
      case .connected: return "연결 확인"
      case .unstable: return "응답 불안정"
      case .rollback: return "원래 망으로 복귀"
      case .retained: return "원래 망 유지"
      case .failed: return "복구 확인 실패"
      case .interrupted: return "비교 중단"
      }
    }
  }
  public let id: UUID
  public let time: Date
  public let origin: Origin
  public let before: QualitySummary
  public fileprivate(set) var after: QualitySummary
  public fileprivate(set) var result: Result
  public fileprivate(set) var secondsToReply: Int?
  public enum FollowUp: String, Codable, Equatable, Sendable {
    case pending, sustained, noGain, interrupted
    public var title: String {
      switch self {
      case .pending: return "5분 동안 개선이 이어지는지 확인 중"
      case .sustained: return "5분 뒤에도 개선 확인"
      case .noGain: return "지속적인 개선을 확인하지 못했어요"
      case .interrupted: return "관측이 끊겨 5분 확인을 중단했어요"
      }
    }
  }
  public private(set) var followUp: FollowUp?
  /// Evidence for a negative follow-up, never a claim about the root cause.
  public enum Finding: String, Codable, Sendable {
    case initial, initialLoss, router, latency, loss, mixed
    public var title: String {
      switch self {
      case .initial: return "조치 직후 3회 관측에서 뚜렷한 개선이 없었어요."
      case .initialLoss: return "조치 직후 3회 관측에서 응답 누락이 기준을 넘었어요."
      case .router: return "공유기 응답이 두 번 연속 늦거나 없었어요."
      case .latency: return "두 번 연속 인터넷 응답이 개선 기준에 못 미쳤어요."
      case .loss: return "두 번 연속 응답 누락이 기준을 넘었어요."
      case .mixed: return "두 번 연속 연결이 불안정했고, 관측된 증상이 달랐어요."
      }
    }
    public var advice: String {
      switch self {
      case .router: return "지금도 느리다면 공유기 가까이에서 응답이 나아지는지 확인하세요."
      case .latency: return "지금도 느리다면 큰 파일 전송을 잠시 멈추고 응답 시간을 비교하세요."
      case .initialLoss, .loss: return "지금도 끊긴다면 공유기 가까이에서 ‘체감 품질’의 응답 누락을 비교하세요."
      case .initial, .mixed: return "지금도 불편하다면 같은 Wi-Fi를 쓰는 다른 기기도 느린지 확인하세요."
      }
    }
  }
  public private(set) var finding: Finding?
  public mutating func record(_ result: FollowUp, finding: Finding? = nil) {
    guard origin != .manual && origin != .unassisted,
      followUp == nil || followUp == .pending
    else { return }
    followUp = result
    self.finding = result == .noGain ? finding : nil
  }
  public mutating func interrupt() {
    if followUp == .pending { followUp = .interrupted }
    if result == .checking { result = .interrupted }
  }
}

/// Only scheduled samples and a real switch (willJoin) enter this tracker.
/// Network names never leave memory. A restart cannot join unrelated series.
public struct ImpactTracker {
  private var network: String?
  private var recent: [Sample] = []
  private var pending: Impact?
  private var expected: String?
  private var followup: [Sample] = []
  private var outage: [Sample] = []
  private var returning: [Sample] = []
  private var outageStart: Date?
  public init() {}

  @discardableResult public mutating func interrupt() -> Impact? {
    var record = pending
    record?.interrupt()
    self = Self()
    return record
  }

  /// Call only when join was attempted, including attempts which rolled back.
  public mutating func switched(
    at time: Date, rules: Rules, outcome: Outcome, manual: Bool, backup: Bool = false
  )
    -> Impact?
  {
    return begin(
      at: time, source: rules.source, target: rules.target, outcome: outcome,
      origin: manual ? .manual : backup ? .backup : .automatic)
  }
  public mutating func reconnected(at time: Date, grant: ReconnectGrant, outcome: Outcome)
    -> Impact?
  {
    begin(at: time, source: grant.name, target: grant.name, outcome: outcome, origin: .reconnect)
  }
  private mutating func begin(
    at time: Date, source: String, target: String, outcome: Outcome, origin: Impact.Origin
  ) -> Impact? {
    let result: Impact.Result
    switch outcome {
    case .changed: result = .checking
    case .restored: result = .rollback
    case .retained: result = .retained
    case .failed: result = .failed
    case .cancelled: result = .interrupted
    case .unavailable, .heldForAudio, .heldForTransfer, .heldUnknown, .dryRun: return nil
    }
    let fresh = recent.last.map { (0...90).contains(time.timeIntervalSince($0.time)) } == true
    let rows = network == source && fresh ? recent : []
    let record = Impact(
      id: UUID(), time: time, origin: origin,
      before: QualitySummary(rows), after: QualitySummary([]), result: result)
    let start = outageStart
    self = Self()
    if outcome == .changed || outcome == .restored || outcome == .retained {
      pending = record
      expected = outcome == .changed ? target : source
      if rows.count == 3 && rows.allSatisfy({ !$0.reachable }) {
        outageStart = start ?? rows.first?.time
      }
    }
    return record
  }

  public mutating func observe(_ link: Link) -> Impact? {
    let sample = link.sample
    guard let name = link.name, !name.isEmpty, sample.active, sample.quality != nil else {
      return interrupt()
    }
    var ended: Impact?
    if let pending, followup.isEmpty,
      !(0...90).contains(sample.time.timeIntervalSince(pending.time))
    {
      ended = interrupt()
    }
    if let expected, expected != name { ended = interrupt() }
    if let network, network != name { ended = interrupt() ?? ended }
    if let last = recent.last {
      let dt = sample.time.timeIntervalSince(last.time)
      if dt < 0 || dt > 90 { ended = interrupt() ?? ended } else if dt < 20 { return nil }
    }
    network = name
    recent = Array((recent + [sample]).suffix(3))
    if var record = pending {
      followup.append(sample)
      record.after = QualitySummary(followup)
      if followup.count < 3 {
        pending = record
        return record
      }
      if record.result == .checking {
        if record.after.replies != 3 {
          record.result = .unstable
        } else if record.before.count == 3 && record.before.replies == 0 && record.before.sent == 15
        {
          record.result = .recovered
          if let start = outageStart {
            record.secondsToReply = max(0, Int(followup[0].time.timeIntervalSince(start)))
          }
        } else if record.before.rttCount == 3,
          let old = record.before.latency, let new = record.after.latency,
          followup.allSatisfy({ $0.remote != nil })
        {
          let threshold = max(5, old * 0.2)
          record.result = abs(old - new) < threshold ? .similar : new < old ? .lower : .higher
        } else {
          record.result = .connected
        }
      }
      pending = nil
      expected = nil
      followup = []
      outageStart = nil
      return record
    }

    if !sample.reachable && sample.quality?.echoes == nil {
      outage = []
      returning = []
      outageStart = nil
    } else if !sample.reachable {
      returning = []
      if outage.isEmpty { outageStart = sample.time }
      outage = Array((outage + [sample]).suffix(3))
    } else if outage.count == 3, let start = outageStart {
      returning.append(sample)
      if returning.count == 3 {
        let record = Impact(
          id: UUID(), time: returning[0].time, origin: .unassisted,
          before: QualitySummary(outage), after: QualitySummary(returning), result: .recovered,
          secondsToReply: max(0, Int(returning[0].time.timeIntervalSince(start))))
        outage = []
        returning = []
        outageStart = nil
        return record
      }
    } else {
      outage = []
      outageStart = nil
    }
    return ended
  }
}

extension Impact {
  public var reductionMS: Double? {
    guard result == .lower, before.rttCount == 3, after.rttCount == 3,
      let old = before.latency, let new = after.latency,
      old - new >= max(5, old * 0.2)
    else { return nil }
    return old - new
  }
}

/// Rolling seven days of the retained receipts. All real automatic attempts
/// are in the denominator, including failed, pending and interrupted checks.
public struct ImpactSummary: Equatable, Sendable {
  public private(set) var attempts = 0
  public private(set) var sustained = 0
  public private(set) var pending = 0
  public private(set) var interrupted = 0
  public private(set) var recovered = 0
  public private(set) var faster = 0
  public private(set) var unassisted = 0
  public let medianReduction: Double?
  public var improved: Int { recovered + faster }
  public init(_ items: [Impact], now: Date) {
    var ids = Set<UUID>()
    var gains: [Double] = []
    for item in items.prefix(100) {
      guard (0..<604800).contains(now.timeIntervalSince(item.time)),
        ids.insert(item.id).inserted, item.origin != .manual
      else { continue }
      let automatic = item.origin != .unassisted
      if automatic {
        attempts += 1
        if item.followUp == .pending { pending += 1 }
        if item.followUp == .interrupted { interrupted += 1 }
      }
      guard item.before.count == 3, item.after.count == 3, item.after.replies == 3 else { continue }
      if item.result == .recovered && item.before.sent == 15 && item.before.replies == 0 {
        if automatic {
          recovered += 1
          if item.followUp == .sustained { sustained += 1 }
        } else {
          unassisted += 1
        }
      } else if automatic, let gain = item.reductionMS {
        faster += 1
        if item.followUp == .sustained { sustained += 1 }
        gains.append(gain)
      }
    }
    medianReduction = QualitySummary.median(gains)
  }
}
