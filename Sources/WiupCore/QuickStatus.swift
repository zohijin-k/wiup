import Foundation

/// One verdict and at most one suggested action for the menu bar.
public struct QuickStatus: Equatable {
  public enum Action: Equatable {
    case check, resume, compare
    case resolve(Remedy.Destination)
  }
  public let title: String
  public let hint: String
  public let action: Action?
  public let indicator: Indicator

  public init(
    _ monitor: Monitor, paused: Bool = false, repairing: Bool = false,
    manual: Sample? = nil, checking: Bool = false, remedy: Remedy? = nil, tcpReached: Bool = false,
    slowdown: Slowdown? = nil, personalTitle: String? = nil, experience: Experience.Finding? = nil,
    watch: EarlyWatch.Signal? = nil
  ) {
    let scheduled = Indicator.resolve(monitor, paused: paused, repairing: repairing)
    if paused {
      self.init("관측 일시 정지", "자동 관리도 멈춰 있어요.", .inactive, .resume)
    } else if repairing {
      self.init("연결 복구 중", "wiup이 연결을 확인하고 있어요.", .repairing)
    } else if let remedy, remedy.isSecurity {
      self.init(remedy.title, remedy.hint, .degraded, .resolve(.wifi))
    } else if checking {
      self.init("다시 확인 중", "잠시만 기다려 주세요.", .inactive)
    } else if let manual {
      let result = Monitor([manual], now: manual.time, silentRouter: monitor.routerSilent)
      switch result.advice {
      case .stable, .weakButResponsive:
        self.init("다시 확인했어요", "지금은 정상적으로 응답해요.", .normal)
      case .offline:
        self.init("아직 응답이 없어요", "다른 기기에서도 웹을 열어 보세요.", .degraded, .compare)
      case .internetSlow, .routerSlow:
        self.init("아직 느려요", "다른 Wi-Fi의 신호를 비교해 보세요.", .degraded, .compare)
      default:
        self.init(result.statusTitle, result.nextStep, .inactive)
      }
    } else if let remedy {
      self.init(remedy.title, remedy.hint, .degraded, .resolve(remedy.destination))
    } else if tcpReached {
      self.init("외부 연결 확인됨", "응답 시간만 측정하지 못했어요.", .normal)
    } else if let experience {
      self.init(experience.title, experience.hint, scheduled)
    } else if let slowdown {
      self.init(slowdown.title, slowdown.hint, scheduled)
    } else if let personalTitle {
      self.init(personalTitle, "연결을 유지하고 다시 확인할게요.", scheduled)
    } else if let watch, monitor.advice == .stable || monitor.advice == .weakButResponsive {
      self.init(watch.kind.title, "지금은 그대로 쓰세요. 다음 변화를 살필게요.", scheduled)
    } else {
      switch monitor.advice {
      case .stable:
        self.init("연결 정상", "편하게 사용하세요.", scheduled)
      case .weakButResponsive:
        self.init("연결 정상", "신호가 약해도 지금은 잘 연결돼 있어요.", scheduled)
      case .unstable:
        self.init("현재 응답 정상", "최근에 지연이 있어 지켜보고 있어요.", scheduled)
      case .offline:
        self.init("연결 확인 중", "wiup이 자동으로 다시 확인할게요.", scheduled)
      case .routerSlow, .internetSlow:
        self.init(monitor.statusTitle, "wiup이 계속 지켜보고 있어요.", scheduled)
      case .waiting:
        self.init("연결 확인 대기", "Wi-Fi에 연결하면 확인할게요.", .inactive)
      case .missingRouter, .missingSignal:
        self.init(monitor.statusTitle, monitor.nextStep, .inactive, .check)
      }
    }
  }

  private init(_ title: String, _ hint: String, _ indicator: Indicator, _ action: Action? = nil) {
    self.title = title
    self.hint = hint
    self.indicator = indicator
    self.action = action
  }
}

extension Remedy {
  var hint: String {
    switch self {
    case .openNetwork: return "민감한 작업은 핫스팟에서 하세요."
    case .weakEncryption: return "신뢰하는 다른 망을 선택하세요."
    case .securityChanged: return "자동 조치 보류 · 다른 망을 쓰세요."
    case .portal: return "공식 Wi-Fi인지 확인한 뒤 로그인하세요."
    case .wan: return "인터넷 선과 모뎀 전원을 확인하세요."
    case .weak: return "공유기 가까이 가거나 신호를 비교하세요."
    case .upstream: return "다른 기기도 안 되면 다른 망을 쓰세요."
    case .reconnect: return "아는 망에 다시 연결하세요."
    case .restore: return "원래 쓰던 망을 선택하세요."
    case .access: return "위치 서비스에서 wiup을 허용하세요."
    }
  }
}
