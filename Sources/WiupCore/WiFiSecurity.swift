import Foundation

/// The link mode reported by CoreWLAN is evidence about encryption only.
public enum WiFiSecurity: String, Codable, Sendable, CaseIterable {
  case open, legacy, wpa2, transition, wpa3, enterprise, enhancedOpen, unknown
  public var label: String {
    switch self {
    case .open: return "암호화 없음"
    case .legacy: return "구형 보안"
    case .wpa2: return "WPA2"
    case .transition: return "WPA2/3"
    case .wpa3: return "WPA3"
    case .enterprise: return "기업용 보안"
    case .enhancedOpen: return "OWE"
    case .unknown: return "보안 미확인"
    }
  }
  public var personal: Bool { self == .wpa2 || self == .wpa3 || self == .transition }
  /// Transition networks may negotiate WPA2. Never treat them as WPA3-only.
  public func permits(_ current: WiFiSecurity) -> Bool {
    personal && current.personal && (self != .wpa3 || current == .wpa3)
  }
}

public struct SecurityCheck: Equatable, Sendable {
  public let mode: WiFiSecurity
  public let warning: Remedy?
  public let differentRadio: Bool
  public let identified: Bool
  public let registered: Bool
  public let baseline: WiFiSecurity?
  public var permitsChange: Bool {
    identified && mode.personal && warning == nil && !differentRadio
  }
  public var caption: String {
    if warning != nil { return mode.label }
    if differentRadio { return "등록 지점과 다름" }
    if !identified && mode.personal { return "접속 지점 미확인" }
    return mode.label
  }
  public var explanation: String {
    if let warning { return warning.instruction }
    if differentRadio {
      return "등록한 Wi-Fi와 이름은 같지만 접속 지점이 달라요. 메시 공유기에서도 생길 수 있어요. 공식 망인지 확인한 후 내 Wi-Fi에 별도로 등록하세요."
    }
    if mode == .unknown { return "Mac에서 보안 방식을 확인할 수 없어요. Wi-Fi 설정에서 연결 정보를 확인하세요." }
    if !identified { return "접속 지점을 확인할 수 없어요. Wi-Fi 이름과 위치 접근 권한을 확인하세요." }
    if !mode.personal { return "외부에서는 직원이나 네트워크 관리자에게 공식 Wi-Fi 이름을 확인하세요." }
    return registered
      ? "등록한 접속 지점과 일치해요. 이름과 식별값만으로 운영자를 확인할 수는 없어요."
      : "개인용 암호화를 사용해요. 공용 장소에서는 직원에게 공식 Wi-Fi 이름을 확인하세요."
  }
  public init(mode: WiFiSecurity, key: ReconnectGrant?, book: PlaceBook) {
    self.mode = mode
    identified = key != nil
    let place = book[key]
    registered = place != nil
    baseline = place?.securityFloor
    differentRadio =
      key.map { k in place == nil && book.items.contains { $0.key.name == k.name } } ?? false
    if mode == .open {
      warning = .openNetwork
    } else if mode == .legacy {
      warning = .weakEncryption
    } else if let place, mode != .unknown,
      place.personal != mode.personal || place.securityFloor?.permits(mode) == false
    {
      warning = .securityChanged
    } else {
      warning = nil
    }
  }
}

/// Security notices are session-only. Do not write identifiers of public networks to the journal.
public struct SecurityNotice {
  private var key: ReconnectGrant?
  public private(set) var warning: Remedy?
  public private(set) var episode: UUID?
  public init() {}
  public mutating func update(_ check: SecurityCheck?, key: ReconnectGrant?) {
    guard let next = check?.warning else {
      self = Self()
      return
    }
    if next != warning || self.key != key { episode = UUID() }
    warning = next
    self.key = key
  }
}
