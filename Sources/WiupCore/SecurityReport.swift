import Foundation

/// A description of one Mac observation. The report cannot enable or change policy.
public struct SecurityReport: Equatable, Sendable {
  public enum Action: Equatable, Sendable {
    case settings, access
    public var label: String { self == .access ? "위치 권한 확인" : "Wi-Fi 설정 열기" }
  }

  public enum Login: Equatable, Sendable {
    case disabled, untested, inconclusive, expected, suspected, repeated
    public init(enabled: Bool, evidence: PortalEvidence?, repeated: Bool) {
      if !enabled {
        self = .disabled
      } else if repeated {
        self = .repeated
      } else {
        switch evidence {
        case .clear: self = .expected
        case .intercepted: self = .suspected
        case .unknown: self = .inconclusive
        case nil: self = .untested
        }
      }
    }
    public var label: String {
      switch self {
      case .disabled: return "감지 꺼짐"
      case .untested: return "이번 관측에서는 검사하지 않음"
      case .inconclusive: return "검사 결과 불확실"
      case .expected: return "예상한 응답을 받음"
      case .suspected: return "로그인 징후 1회"
      case .repeated: return "로그인 징후 반복"
      }
    }
    public var needsReview: Bool { self == .suspected || self == .repeated }
  }

  public let check: SecurityCheck
  public let login: Login
  public let sampledAt: Date
  public let needsAccess: Bool
  public init(check: SecurityCheck, sampledAt: Date, login: Login, needsAccess: Bool) {
    self.check = check
    self.sampledAt = sampledAt
    self.login = login
    self.needsAccess = needsAccess
  }
  public static func isFresh(_ time: Date, at now: Date) -> Bool {
    (0...90).contains(now.timeIntervalSince(time))
  }

  public var modeName: String {
    switch check.mode {
    case .wpa2, .wpa3: return check.mode.label + " 개인용"
    case .transition: return "WPA2/WPA3 혼합"
    case .legacy: return "WEP 또는 구형 WPA"
    case .enhancedOpen: return "OWE 계열"
    default: return check.mode.label
    }
  }
  public var radio: String {
    if !check.identified { return "이름 또는 식별값 미확인" }
    if check.differentRadio { return "등록한 이름과 같지만 식별값이 다름" }
    return check.registered ? "등록한 이름과 식별값이 모두 일치" : "내 Wi-Fi에 등록되지 않음"
  }
  public var baseline: String {
    if !check.identified { return "접속 지점 확인 필요" }
    if let saved = check.baseline { return saved.label }
    return check.registered ? "저장된 보안 기준 없음" : "비교할 등록 정보 없음"
  }
  public var finding: String {
    switch check.warning {
    case .openNetwork: return "이 Wi-Fi는 무선 구간을 암호화하지 않아요."
    case .weakEncryption: return "오래된 보안 방식이라 wiup이 자동 전환과 재연결을 보류했어요."
    case .securityChanged:
      if let saved = check.baseline {
        return "저장한 \(saved.label) 기준과 달리 지금은 \(check.mode.label)로 연결됐어요."
      }
      return "현재 보안 방식이 등록 당시의 개인용 여부와 달라요."
    default: break
    }
    if check.differentRadio { return "접속 지점이 달라요. 여러 공유기가 이름을 공유할 때도 나타날 수 있어요." }
    if check.mode == .unknown { return "Mac에서 보안 방식을 읽지 못해 위험 여부를 판단할 수 없어요." }
    if !check.identified { return "접속 지점을 식별할 수 없어 등록한 망과 비교할 수 없어요." }
    if login.needsReview { return "로그인이 필요할 수 있어요. 안내 화면만으로 운영자의 신원을 알 수 없어요." }
    if !check.mode.personal { return "wiup은 이 보안 방식에서 자동 전환과 재연결을 지원하지 않아요." }
    if !check.registered { return "개인용 암호화는 확인했어요. 이전에 쓰던 접속 지점인지는 알 수 없어요." }
    if check.baseline == nil { return "접속 지점은 일치하지만 보안 수준의 변화를 비교할 기준이 없어요." }
    return "등록한 지점의 기준과 비교했을 때 보안 수준이 낮아진 징후는 없어요."
  }
  public var limited: Bool { !check.permitsChange || login.needsReview }
  public var offerAction: Bool { limited || !check.registered }
  public var action: Action {
    if check.warning == nil && !check.identified && needsAccess && check.mode.personal {
      return .access
    }
    return .settings
  }
  public var advice: String {
    if check.warning == .securityChanged { return "다른 망으로 옮긴 뒤 관리자에게 보안 설정이 바뀌었는지 확인하세요." }
    if check.warning == .weakEncryption { return "개인 핫스팟이나 신뢰하는 WPA2·WPA3 망으로 바꾸세요." }
    if let issue = check.warning { return issue.instruction }
    if action == .access { return "등록한 망과 비교하려면 wiup의 위치 접근을 허용하세요." }
    if login.needsReview { return "로그인 전에 직원에게 공식 Wi-Fi 이름과 접속 절차를 확인하세요." }
    if check.mode == .unknown || !check.identified { return "Mac의 Wi-Fi 설정에서 연결 정보를 확인하세요." }
    if check.differentRadio || !check.registered || !check.mode.personal {
      return "외부에서는 공식 Wi-Fi 이름을 확인하고, 의심되면 개인 핫스팟을 쓰세요."
    }
    return "이 기준으로는 지금 따로 할 일이 없어요."
  }
  public var limits: String {
    "운영자의 신원, 로그인 페이지의 진위, DNS 변조와 통신 가로채기, 공유기 취약점은 검사하지 않아요."
  }
}
