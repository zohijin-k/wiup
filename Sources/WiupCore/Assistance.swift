import Foundation

/// Each recommendation has exactly one destination. Never include a saved network name.
public enum Remedy: String, Codable, CaseIterable, Sendable {
  case weak, upstream, reconnect, restore, access, wan, portal
  case openNetwork, weakEncryption, securityChanged
  public var isSecurity: Bool {
    self == .openNetwork || self == .weakEncryption || self == .securityChanged
  }

  public enum Destination: String, CaseIterable, Sendable {
    case compare, wifi, location, router, login
    public var label: String {
      switch self {
      case .compare: return "Wi-Fi 비교"
      case .wifi: return "Wi-Fi 설정 열기"
      case .location: return "위치 권한 확인"
      case .login: return "로그인 화면 열기"
      case .router: return "집 공유기 확인"
      }
    }
  }
  public var destination: Destination {
    switch self {
    case .portal: return .login
    case .wan: return .router
    case .weak: return .compare
    case .access: return .location
    default: return .wifi
    }
  }
  public var title: String {
    switch self {
    case .openNetwork: return "암호화되지 않은 Wi-Fi예요"
    case .weakEncryption: return "Wi-Fi 보안이 취약해요"
    case .securityChanged: return "Wi-Fi 보안 방식이 바뀌었어요"
    case .portal: return "Wi-Fi 로그인이 필요해 보여요"
    case .wan: return "공유기의 인터넷 연결이 끊겼어요"
    case .weak: return "신호가 약하고 인터넷이 안 돼요"
    case .upstream: return "공유기만 응답해요"
    case .reconnect: return "연결을 확인해 주세요"
    case .restore: return "Wi-Fi 복구를 확인할 수 없어요"
    case .access: return "자동 전환에 권한이 필요해요"
    }
  }
  public var instruction: String {
    switch self {
    case .openNetwork: return "민감한 작업은 개인 핫스팟에서 하세요. 공공 Wi-Fi는 공식 이름을 확인하고 자동 연결을 꺼 두세요."
    case .weakEncryption: return "오래된 보안 방식이에요. 개인 핫스팟이나 신뢰하는 WPA2·WPA3 망으로 바꾸세요."
    case .securityChanged: return "등록한 망의 보안 방식과 달라 wiup이 자동 조치를 멈췄어요. 연결을 바꾸고 관리자에게 변경 여부를 확인하세요."
    case .portal: return "이용 약관이나 로그인을 확인하세요. 연결한 장소의 공식 Wi-Fi인지 먼저 확인해 주세요."
    case .wan: return "공유기의 인터넷 선과 모뎀 전원을 확인하세요. 둘 다 정상이면 통신사에 문의하세요."
    case .weak: return "공유기 가까이 이동하거나 더 강한 Wi-Fi를 찾아보세요."
    case .upstream: return "다른 Wi-Fi로 바꿔 보세요. 같은 망에서 휴대폰도 안 되면 통신사에 문의하세요."
    case .reconnect: return "공유기와 인터넷 응답이 없어요. Wi-Fi 설정에서 아는 망에 다시 연결하세요."
    case .restore: return "Wi-Fi 설정에서 원래 쓰던 망을 선택해 다시 연결하세요."
    case .access: return "인터넷 응답이 없어요. 위치 서비스에서 wiup을 허용하면 자동 전환을 다시 시도할 수 있어요."
    }
  }
}

public struct Assistance: Codable, Equatable, Sendable {
  private var previous: Date?
  private var misses = 0
  private var successes = 0
  public private(set) var episode: UUID?
  public private(set) var remedy: Remedy?
  public private(set) var tcpReached = false
  public init() {}

  /// Restart confirmation after an observation gap, retaining the deduplication
  /// key until two good readings establish that this incident ended.
  public mutating func interrupt() {
    let id = episode
    self = Self()
    episode = id
  }

  /// Only scheduled checks advance the streak. An immediate post-switch check
  /// can resolve an outage, but cannot manufacture a third scheduled miss.
  public mutating func observe(
    _ sample: Sample, tcpReached: Bool = false, afterSwitch: Outcome? = nil,
    accessBlocked: Bool = false, wiredPreferred: Bool = false, wanDisconnected: Bool = false,
    portal: Bool = false
  ) {
    let interval = previous.map { sample.time.timeIntervalSince($0) }
    if let interval, interval > 90 || interval < 0 { interrupt() }
    let lost = afterSwitch == .failed || (afterSwitch == .cancelled && !sample.active)
    guard !wiredPreferred, sample.active || lost || remedy == .restore else {
      interrupt()
      return
    }
    if portal {
      if remedy != .portal || episode == nil { episode = UUID() }
      remedy = .portal
      previous = sample.time
      misses = 0
      successes = 0
      self.tcpReached = false
      return
    }
    if remedy == .portal { self = Self() }
    if (afterSwitch == .changed || afterSwitch == .restored) && sample.remote == nil && !tcpReached
    {
      // A verified switch followed by a single lost ping is a fresh observation.
      interrupt()
      return
    }
    let spaced = previous == nil || (interval ?? 0) >= 20
    self.tcpReached = tcpReached && sample.remote == nil && sample.active
    if sample.active && (sample.remote != nil || tcpReached) {
      misses = 0
      remedy = nil
      if spaced || successes == 0 {
        previous = sample.time
        successes = min(2, successes + 1)
      }
      if successes >= 2 { episode = nil }
      return
    }

    successes = 0
    if spaced && afterSwitch == nil {
      previous = sample.time
      misses = min(misses + 1, 3)
    }
    guard lost || remedy == .restore || misses >= 3 else { return }
    if lost || remedy == .restore {
      remedy = .restore
      previous = sample.time
    } else if wanDisconnected {
      remedy = .wan
    } else if accessBlocked {
      remedy = .access
    } else if sample.local != nil {
      remedy = .upstream
    } else if let dbm = sample.dbm, dbm < -75 {
      remedy = .weak
    } else {
      remedy = .reconnect
    }
    if episode == nil { episode = UUID() }
  }

  public func current(at now: Date) -> Remedy? {
    guard let previous, (0...90).contains(now.timeIntervalSince(previous)) else { return nil }
    return remedy
  }
}
