import Foundation

public enum Mode: String, Sendable, Codable, CaseIterable {
  case monitor = "관측"
  case preview = "모의 실행"
  case automatic = "자동 전환"
}

public struct Rules: Sendable, Codable, Equatable {
  public var source = ""
  public var target = ""
  public var mode = Mode.monitor
  public init() {}

  public static func validName(_ name: String) -> Bool {
    (1...32).contains(name.utf8.count) && !name.hasPrefix("-")
      && name.rangeOfCharacter(from: .controlCharacters) == nil
      && !name.trimmingCharacters(in: .whitespaces).isEmpty
  }
  public var valid: Bool {
    Self.validName(source) && Self.validName(target) && source != target
  }

  public func canSave(hasCurrentName: Bool) -> Bool {
    switch mode {
    case .monitor: return true
    case .preview: return valid
    case .automatic: return valid && hasCurrentName
    }
  }
}

public enum Health: String, Codable {
  case offline = "인터넷 응답 없음"
  case wifi = "Wi-Fi 연결 확인"
  case slow = "인터넷 응답 지연"
  case weak = "약한 Wi-Fi 신호"
  case healthy = "연결 양호"
  case unknown = "측정 보류"
}

public struct Sample: Codable, Equatable {
  public let time: Date
  public let dbm: Int?
  public let local: Double?
  public let remote: Double?
  public let active: Bool
  public let quality: Quality?
  public init(
    time: Date = Date(), dbm: Int?, local: Double?, remote: Double?, active: Bool = true,
    quality: Quality? = nil
  ) {
    self.time = time
    self.dbm = dbm
    self.local = local
    self.remote = remote
    self.active = active
    self.quality = quality
  }
  public var health: Health {
    guard active else { return .unknown }
    guard let remote else { return .offline }
    if let local, local > 80 { return .wifi }
    if remote > 150 { return .slow }
    if let dbm, dbm < -75 { return .weak }
    return .healthy
  }
}

public struct Link {
  public let name: String?
  public let sample: Sample
  public init(_ name: String?, _ sample: Sample) {
    self.name = name
    self.sample = sample
  }
}

public struct Policy {
  private var count = 0
  private var previous: Date?
  private var previousRules: Rules?
  public static let cooldown: TimeInterval = 3600
  public init() {}

  // Only consecutive observations of the explicitly selected source count.
  public mutating func eligible(_ link: Link, rules: Rules, lastAction: Date?) -> Bool {
    let now = link.sample.time
    guard rules.mode != .monitor, rules.valid, link.sample.active, link.name == rules.source,
      lastAction.map({ now.timeIntervalSince($0) >= Self.cooldown }) ?? true
    else {
      self = Policy()
      return false
    }
    if let previous, rules == previousRules, (20...90).contains(now.timeIntervalSince(previous)) {
      count += 1
    } else {
      count = 1
    }
    previous = now
    previousRules = rules
    if count < 3 { return false }
    count = 0
    return true
  }
}

public enum Outcome: String {
  case unavailable = "전환 보류 · 저장된 보호망과 신호를 확인해 줘요"
  case heldForAudio = "전환 보류 · 오디오 사용이 끝나면 다시 확인해요"
  case heldForTransfer = "전환 보류 · 데이터 전송이 줄면 다시 확인해요"
  case heldUnknown = "전환 보류 · 오디오나 전송 상태를 확인하지 못했어요"
  case dryRun = "모의 실행 · 우선 Wi-Fi로 전환할 수 있어요"
  case changed = "우선 Wi-Fi 연결과 인터넷 응답을 확인했어요"
  case retained = "전환 실패 · 원래 연결을 유지했어요"
  case restored = "검증 실패 · 원래 Wi-Fi로 복구했어요"
  case failed = "복구 확인 실패 · Wi-Fi 설정을 확인해 주세요"
  case cancelled = "연결이 바뀌어 전환을 중단했어요"

  public var hold: ActivityHold? { ActivityHold.allCases.first { $0.outcome == self } }
}

public protocol Adapter {
  func ready(_ rules: Rules) -> Bool
  /// Checked before the cooldown is reserved. A hold is not an attempt.
  func activity() -> ActivityHold?
  /// A quick repeat, because joining scans for several seconds before it changes anything.
  func lateActivity() -> ActivityHold?
  func current() -> String?
  /// Call `proceed` immediately before the change and stop if it returns false.
  func join(_ name: String, proceed: () -> Bool) -> Bool
  func verify() -> Link
}

extension Adapter {
  public func activity() -> ActivityHold? { nil }
  public func lateActivity() -> ActivityHold? { nil }
}

public enum Recovery {
  // The caller must durably reserve the cooldown before any mutation. It is released
  // only when a late hold guarantees that nothing was changed.
  public static func run(
    _ rules: Rules, adapter: Adapter, willJoin: () -> Void = {}, release: () -> Void = {},
    reserve: () -> Bool
  ) -> Outcome {
    guard rules.valid, rules.mode != .monitor, adapter.current() == rules.source,
      adapter.ready(rules), adapter.current() == rules.source
    else { return .unavailable }
    if let hold = adapter.activity() { return hold.outcome }
    if rules.mode == .preview { return .dryRun }
    guard reserve(), adapter.current() == rules.source else { return .cancelled }
    willJoin()
    var late: ActivityHold?
    let joined = adapter.join(rules.target) {
      late = adapter.lateActivity()
      return late == nil
    }
    if let late {
      release()
      return late.outcome
    }
    guard joined else { return .cancelled }
    var passes = 0
    for _ in 0..<3 {
      let result = adapter.verify()
      if let name = result.name, name != rules.target && name != rules.source { return .cancelled }
      if result.name == rules.target && result.sample.active && result.sample.remote != nil {
        passes += 1
        if passes == 2 { return .changed }
      } else {
        passes = 0
      }
    }
    let name = adapter.current()
    if name == rules.source { return .retained }
    guard name == rules.target else { return .cancelled }
    guard adapter.join(rules.source, proceed: { true }) else { return .failed }
    for _ in 0..<2 {
      let result = adapter.verify()
      if result.name == rules.source && result.sample.active && result.sample.remote != nil {
        return .restored
      }
    }
    return .failed
  }
}
