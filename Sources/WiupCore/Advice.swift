import Foundation

public enum Advice: Equatable {
  case waiting, offline, routerSlow, internetSlow, missingRouter, missingSignal
  case weakButResponsive, unstable, stable

  public var title: String {
    switch self {
    case .waiting: return "측정 대기"
    case .offline: return "인터넷 응답 없음"
    case .routerSlow: return "공유기 응답 지연"
    case .internetSlow: return "인터넷 응답 지연"
    case .missingRouter: return "공유기 응답 미확인"
    case .missingSignal: return "신호 세기 미확인"
    case .weakButResponsive, .stable: return "연결 정상"
    case .unstable: return "현재 응답 정상"
    }
  }

  public var text: String {
    switch self {
    case .waiting: return "Wi-Fi가 기본 연결인지 확인해 주세요."
    case .offline: return "다시 확인해 보세요. 계속 응답이 없으면 다른 기기에서도 웹을 열어 보세요."
    case .routerSlow: return "공유기 가까이 이동한 뒤 다시 확인해 보세요."
    case .internetSlow: return "큰 파일 전송을 잠시 멈추고 다시 확인해 보세요."
    case .missingRouter: return "인터넷은 응답해요. 공유기는 다음 관측에서 다시 확인할게요."
    case .missingSignal: return "Mac의 Wi-Fi 연결을 확인해 주세요."
    case .weakButResponsive: return "지금은 그대로 써도 돼요. 끊기면 공유기 가까이에서 다시 확인해 보세요."
    case .unstable: return "최근 응답이 불안정했어요. 끊김이 계속되면 다른 Wi-Fi 신호를 비교해 보세요."
    case .stable: return "신호와 응답 시간이 안정적이에요. 지금은 조치가 필요 없어요."
    }
  }
}

extension Monitor {
  /// Raw observations are separate from the decision to ask for help.
  /// Signal strength remains visible in the radio arcs, charts and history.
  public var alert: Advice? {
    if lamp(.internet) == .failure { return .offline }
    if repeated(.router) { return .routerSlow }
    if repeated(.internet) { return .internetSlow }
    return nil
  }

  public var advice: Advice {
    guard let last = recent.last else { return .waiting }
    if let alert { return alert }
    if lamp(.router) == .caution { return .routerSlow }
    if lamp(.internet) == .caution { return .internetSlow }
    if last.local == nil && !routerSilent { return .missingRouter }
    if last.dbm == nil { return .missingSignal }
    if recent.filter({ Zone.internet.lamp($0) >= .caution || Zone.router.lamp($0) >= .caution })
      .count >= 2
    {
      return .unstable
    }
    return signalArcs == 1 ? .weakButResponsive : .stable
  }

  public var statusTitle: String {
    if alert == .routerSlow { return "공유기 지연 반복" }
    if alert == .internetSlow { return "인터넷 지연 반복" }
    return advice.title
  }

  public var nextStep: String {
    if alert == nil && (advice == .routerSlow || advice == .internetSlow) {
      return "다음 관측에서 다시 확인할게요. 지금은 그대로 써도 돼요."
    }
    if routerSilent && advice == .stable {
      return "인터넷 응답은 정상이에요. 이 망의 공유기는 확인 요청에 답하지 않아요. 집 Wi-Fi에서도 이렇다면 Mac의 로컬 네트워크 권한을 확인하세요."
    }
    return advice.text
  }
}

public struct RadioReading: Equatable, Sendable {
  public let name: String
  public let dbm: Int
  public let protected: Bool
  public init(_ name: String, _ dbm: Int, protected: Bool) {
    self.name = name
    self.dbm = dbm
    self.protected = protected
  }
}

/// A transient, local signal comparison. Never infer throughput from RSSI.
public struct SignalComparison: Equatable, Sendable {
  public static let minimumGain = 6
  public let current: RadioReading
  public let alternatives: [RadioReading]
  public let sourceEligible: Bool
  public let time: Date
  public let history: [String: Place.Stats]
  public let sourceKey: ReconnectGrant?
  private let historyKeys: [String: ReconnectGrant]
  public func matchesSelection(source: ReconnectGrant?, target: String, radios: [String?]) -> Bool {
    guard sourceKey == nil || source == sourceKey else { return false }
    guard let expected = historyKeys[target] else { return true }
    return !radios.isEmpty
      && radios.allSatisfy { ReconnectGrant(name: target, accessPoint: $0) == expected }
  }
  public init(
    current: RadioReading, saved: Set<String>, readings: [RadioReading], time: Date = Date(),
    history: [String: Place.Stats] = [:], sourceKey: ReconnectGrant? = nil,
    historyKeys: [String: ReconnectGrant] = [:]
  ) {
    self.sourceKey = sourceKey
    self.historyKeys = historyKeys
    self.history = history
    self.current = current
    self.time = time
    sourceEligible = current.protected && saved.contains(current.name)
    let groups = Dictionary(
      grouping: readings.filter { saved.contains($0.name) && $0.name != current.name }, by: \.name)
    alternatives = groups.compactMap { name, group -> RadioReading? in
      var rules = Rules()
      rules.source = current.name
      rules.target = name
      guard rules.valid, group.allSatisfy(\.protected) else { return nil }
      return group.filter { (-120 ... -1).contains($0.dbm) }.max { $0.dbm < $1.dbm }
    }.sorted { $0.dbm == $1.dbm ? $0.name < $1.name : $0.dbm > $1.dbm }
  }
  public var suggestion: RadioReading? {
    guard sourceEligible, (-120 ... -1).contains(current.dbm) else { return nil }
    let candidates = alternatives.filter { radio in
      guard radio.dbm >= -70, radio.dbm - current.dbm >= Self.minimumGain else { return false }
      if let record = history[radio.name], record.count >= 10 { return record.reliable }
      return true
    }
    // Retain the signal order unless recent, repeated observations support a choice.
    let proven = candidates.filter { history[$0.name]?.reliable == true }
    return proven.min { a, b in
      guard let x = history[a.name], let y = history[b.name] else { return false }
      if x.percent != y.percent { return (x.percent ?? 0) > (y.percent ?? 0) }
      if x.median != y.median { return (x.median ?? 0) < (y.median ?? 0) }
      return a.dbm > b.dbm
    } ?? candidates.first
  }
  public func oneTimeRules(confirmedTarget: String, now: Date, lastAction: Date?) -> Rules? {
    guard (0...60).contains(now.timeIntervalSince(time)),
      lastAction.map({ now.timeIntervalSince($0) >= Policy.cooldown }) ?? true,
      let best = suggestion, best.name == confirmedTarget
    else { return nil }
    var rules = Rules()
    rules.mode = .automatic
    rules.source = current.name
    rules.target = best.name
    return rules
  }
}
