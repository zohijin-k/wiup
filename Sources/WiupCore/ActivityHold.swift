import Foundation

/// Moving to a preferred network is optional, so it must not interrupt work in progress.
public enum ActivityHold: String, Codable, CaseIterable, Sendable {
  case audio, transfer, unknown

  public var title: String {
    switch self {
    case .audio: return "오디오 사용"
    case .transfer: return "데이터 전송"
    case .unknown: return "상태 확인 불가"
    }
  }
  public var outcome: Outcome {
    switch self {
    case .audio: return .heldForAudio
    case .transfer: return .heldForTransfer
    case .unknown: return .heldUnknown
    }
  }

  /// Bytes in either direction over about one second, roughly 0.5 Mbps. Ordinary
  /// background traffic often passes the stricter 32 KiB limit used for reconnects.
  public static let limit: UInt64 = 65536

  /// Audio only needs protection while the internet responds. Transfers can be local.
  /// A missing reading or a counter reset cannot prove that this Mac is idle.
  public static func check(
    online: Bool, audio: Bool?, before: ByteCount?, after: ByteCount?
  ) -> ActivityHold? {
    if online && audio == true { return .audio }
    guard let before, let after, after.down >= before.down, after.up >= before.up else {
      return .unknown
    }
    if after.down - before.down >= limit || after.up - before.up >= limit { return .transfer }
    return online && audio == nil ? .unknown : nil
  }
}

/// Counts held switches by reason. Repeated checks during one call are one occasion.
/// Stores no network, app or device identity.
public struct HoldHistory: Codable, Equatable, Sendable {
  struct Occasion: Codable, Equatable, Sendable {
    let reason: ActivityHold
    let start: Date
    var last: Date
  }
  static let window: TimeInterval = 30 * 86400
  // Three observations can take up to 270 seconds.
  static let gap: TimeInterval = 300
  private(set) var occasions: [Occasion] = []
  public init() {}

  public mutating func record(_ reason: ActivityHold, at now: Date) {
    if let index = occasions.firstIndex(where: {
      $0.reason == reason && (0...Self.gap).contains(now.timeIntervalSince($0.last))
    }) {
      occasions[index].last = now
    } else {
      occasions.insert(Occasion(reason: reason, start: now, last: now), at: 0)
    }
    occasions = Array(
      occasions.filter { now.timeIntervalSince($0.last) < Self.window }.prefix(500))
  }

  public func count(_ reason: ActivityHold, now: Date) -> Int {
    occasions.filter {
      $0.reason == reason && (0..<Self.window).contains(now.timeIntervalSince($0.last))
    }.count
  }
  public func summary(now: Date) -> String? {
    let parts = ActivityHold.allCases.compactMap { reason -> String? in
      let total = count(reason, now: now)
      return total > 0 ? "\(reason.title) \(total)회" : nil
    }
    return parts.isEmpty ? nil : parts.joined(separator: "  ·  ")
  }
}
