import Foundation

/// Coarse overlap estimate, not airtime utilization. No network or device IDs.
public struct ChannelSurvey: Equatable, Sendable {
  public enum Band: String, Sendable {
    case low = "2.4 GHz"
    case high = "5 GHz"
  }
  public struct Radio: Sendable {
    public let channel: Int
    public let dbm: Int
    public init(_ channel: Int, _ dbm: Int) {
      self.channel = channel
      self.dbm = dbm
    }
  }
  public let band: Band
  public let channel: Int
  public let nearby: Int
  public let alternative: Int?
  public let time: Date

  public init?(band: Band, channel: Int, supported: Set<Int>, others: [Radio], time: Date = Date())
  {
    let blocks = [
      [36, 40, 44, 48], [52, 56, 60, 64], [100, 104, 108, 112], [116, 120, 124, 128],
      [132, 136, 140, 144], [149, 153, 157, 161], [165],
    ]
    func group(_ number: Int) -> Int? {
      band == .low
        ? ((1...13).contains(number) ? number : nil) : blocks.firstIndex { $0.contains(number) }
    }
    guard let current = group(channel) else { return nil }
    func overlap(_ number: Int) -> [Radio] {
      others.filter { radio in
        guard (-85 ... -1).contains(radio.dbm), let a = group(number), let b = group(radio.channel)
        else { return false }
        return band == .low ? abs(a - b) < 5 : a == b
      }
    }
    func score(_ number: Int) -> Int {
      overlap(number).reduce(0) { $0 + ($1.dbm >= -65 ? 4 : $1.dbm >= -75 ? 2 : 1) }
    }
    let candidates = (band == .low ? [1, 6, 11] : [36, 149]).filter {
      supported.contains($0) && group($0) != current
    }
    let currentScore = score(channel)
    let best = candidates.min { score($0) < score($1) }
    self.band = band
    self.channel = channel
    nearby = overlap(channel).count
    self.time = time
    if let best, currentScore >= 4, score(best) * 2 <= currentScore {
      alternative = best
    } else {
      alternative = nil
    }
  }
}
