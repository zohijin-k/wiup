import Foundation

/// Overall menu state. A yellow indicator always represents real work.
public enum Indicator: String, CaseIterable, Sendable {
  case degraded = "확인 필요"
  case repairing = "자동 개선 중"
  case normal = "조치 불필요"
  case inactive = "관측 꺼짐"

  public static func resolve(
    _ monitor: Monitor, paused: Bool, repairing: Bool, remedy: Remedy? = nil
  ) -> Self {
    if paused { return .inactive }
    if repairing { return .repairing }
    if remedy != nil { return .degraded }
    return monitor.count(.unknown) == 0 ? .normal : .inactive
  }

  // Center of the dot in a square whose positive Y direction is down.
  public var restY: Double {
    switch self {
    case .normal: return 0.174
    case .repairing: return 0.37
    case .degraded, .inactive: return 0.562
    }
  }

  public func y(elapsed: Double, from: Double, reduceMotion: Bool) -> Double {
    if reduceMotion { return restY }
    let duration = 0.36
    let t = min(1, max(0, elapsed / duration))
    let interpolated = from + (restY - from) * t * t * (3 - 2 * t)
    if self == .repairing && elapsed > duration {
      return restY - 0.083 * sin((elapsed - duration) * 2 * .pi / 1.45)
    }
    return interpolated
  }
}
