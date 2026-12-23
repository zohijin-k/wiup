import Foundation

/// Manual capacity tests and sampled traffic answer different questions.
public struct SpeedComparison {
  public let speed: Speed
  public let count: Int
  public let typicalUp: Double?
  public let typicalDown: Double?
  public let slowerUp: Bool
  public let slowerDown: Bool
  public let loadedDelay: Bool
  public init(_ speed: Speed, previous: [Speed]) {
    self.speed = speed
    let prior = previous.filter {
      let dt = speed.time.timeIntervalSince($0.time)
      return dt > 0 && dt <= 604800 && $0.up > 0 && $0.down > 0
    }.suffix(5)
    count = prior.count
    let up = count >= 3 ? QualitySummary.median(prior.map(\.up)) : nil
    let down = count >= 3 ? QualitySummary.median(prior.map(\.down)) : nil
    typicalUp = up
    typicalDown = down
    slowerUp = up.map { speed.up <= 0.7 * $0 } ?? false
    slowerDown = down.map { speed.down <= 0.7 * $0 } ?? false
    if let idle = speed.idleHTTP, let loaded = speed.loadedHTTP {
      loadedDelay = loaded >= max(idle + 50, 2 * idle)
    } else {
      loadedDelay = false
    }
  }
  public var headline: String? {
    if slowerUp && slowerDown { return "받기와 보내기가 모두 느려졌어요" }
    if slowerUp { return "보내기가 평소보다 느려요" }
    if slowerDown { return "받기가 평소보다 느려요" }
    if loadedDelay { return "전송 중 응답이 느려졌어요" }
    return nil
  }
  public var guidance: String? {
    if slowerUp && slowerDown { return "큰 파일 전송을 잠시 멈추고 다시 측정해 보세요." }
    if slowerUp { return "사진 전송이 늦다면 백업이나 동기화를 잠시 멈춰 보세요." }
    if slowerDown { return "영상이 끊긴다면 다른 다운로드를 잠시 멈춰 보세요." }
    if loadedDelay { return "통화나 영상을 볼 때는 대용량 전송을 잠시 미뤄 보세요." }
    return nil
  }
}
