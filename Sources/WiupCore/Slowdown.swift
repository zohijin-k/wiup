import Foundation

/// Interface totals exist only for the current association, never in the journal.
public struct MacTrafficTrend {
  private var last: (ReconnectGrant, Date, ByteCount)?
  private var baseline = HomeTrend()
  public var hint: HomeTrend.Direction? { baseline.hint }
  public init() {}
  public mutating func observe(_ sample: Sample, key: ReconnectGrant?, bytes: ByteCount?) {
    guard sample.active, let key, let bytes else {
      self = Self()
      return
    }
    defer { last = (key, sample.time, bytes) }
    guard let (previousKey, time, count) = last, key == previousKey,
      let usage = Usage(
        previous: count, current: bytes, seconds: sample.time.timeIntervalSince(time))
    else {
      baseline = HomeTrend()
      return
    }
    baseline.observe(sample, usage: usage)
  }
}

/// Explain a repeatable pattern. These hints never drive notifications or switching.
public enum Slowdown: Equatable, Sendable {
  case signal, local
  case channel(Int)
  case upstream, macUpload, macDownload, homeUpload, homeDownload

  public static func detect(
    _ monitor: Monitor, mac: HomeTrend.Direction? = nil,
    home: HomeTrend.Direction? = nil, survey: ChannelSurvey? = nil,
    band: String = "", channel: Int = 0, now: Date = Date()
  ) -> Self? {
    let pair = monitor.recent.suffix(2)
    guard pair.count == 2, pair.allSatisfy({ $0.remote != nil && $0.local != nil }) else {
      return nil
    }
    if pair.allSatisfy({ Zone.router.lamp($0) == .caution }) {
      if pair.allSatisfy({ Zone.wifi.lamp($0) == .caution }) { return .signal }
      guard pair.allSatisfy({ Zone.wifi.lamp($0) == .good }),
        let survey, survey.band.rawValue == band, survey.channel == channel,
        (0...300).contains(now.timeIntervalSince(survey.time)), let better = survey.alternative
      else { return .local }
      return .channel(better)
    }
    guard pair.allSatisfy({ Zone.router.lamp($0) == .good && Zone.internet.lamp($0) == .caution })
    else { return nil }
    if let mac { return mac == .upload ? .macUpload : .macDownload }
    if let home { return home == .upload ? .homeUpload : .homeDownload }
    return .upstream
  }
  public var title: String {
    switch self {
    case .signal: return "신호 약함 · 공유기 지연"
    case .local: return "공유기 응답 지연"
    case .channel: return "채널 간섭 가능성"
    case .upstream: return "외부 인터넷 응답 지연"
    case .macUpload: return "이 Mac의 업로드 증가"
    case .macDownload: return "이 Mac의 다운로드 증가"
    case .homeUpload: return "집 전체 업로드 증가"
    case .homeDownload: return "집 전체 다운로드 증가"
    }
  }
  public var hint: String {
    switch self {
    case .signal: return "공유기 가까이에서 다시 확인해 보세요."
    case .local: return "공유기까지의 응답이 계속 느려요."
    case .channel: return "주변 신호가 겹쳐요. 자동 채널을 확인하세요."
    case .upstream: return "다른 기기에서도 느린지 확인해 보세요."
    case .macUpload, .homeUpload: return "사진 백업이나 파일 전송을 잠시 멈춰 보세요."
    case .macDownload, .homeDownload: return "큰 파일을 받고 있다면 잠시 멈춰 보세요."
    }
  }
  public var guidance: String {
    switch self {
    case .signal: return "신호가 약하고 공유기 응답도 두 번 연속 느렸어요. " + hint
    case .local: return "공유기까지의 응답이 두 번 연속 느렸어요. 가까이 이동해도 느리면 주변 신호가 겹치는지 확인해 보세요."
    case .channel(let number):
      return "공유기 응답이 느리고 주변 신호가 겹쳐요. 채널 \(number) 쪽이 덜 겹쳐 보여요. 공유기의 자동 채널 설정을 확인하세요."
    case .upstream: return "공유기는 두 번 모두 빠르게 응답했지만 외부 응답은 150 ms를 넘었어요. " + hint
    default: return "전송량이 늘면서 인터넷 응답도 느려졌어요. " + hint
    }
  }
}
