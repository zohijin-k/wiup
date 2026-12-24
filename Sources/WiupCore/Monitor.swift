import Foundation

public enum Lamp: Int, Comparable {
  case good, unknown, caution, failure
  public static func < (lhs: Lamp, rhs: Lamp) -> Bool { lhs.rawValue < rhs.rawValue }
  public var title: String { ["정상", "미확인", "주의", "실패"][rawValue] }
}
public enum Zone: String, CaseIterable {
  case wifi = "무선 신호"
  case router = "공유기"
  case internet = "인터넷"
  public var unit: String { self == .wifi ? "dBm" : "ms" }
  public var target: String {
    switch self {
    case .wifi: return "−75 dBm 이상"
    case .router: return "80 ms 이하"
    case .internet: return "150 ms 이하"
    }
  }
  public func value(_ s: Sample) -> Double? {
    guard s.active else { return nil }
    switch self {
    case .wifi: return s.dbm.map(Double.init)
    case .router: return s.local
    case .internet: return s.remote
    }
  }
  public func rate(_ v: Double?) -> Lamp {
    guard let v else { return .unknown }
    switch self {
    case .wifi: return v < -75 ? .caution : .good
    case .router: return v > 80 ? .caution : .good
    case .internet: return v > 150 ? .caution : .good
    }
  }
  public func lamp(_ s: Sample) -> Lamp {
    if self == .internet && s.active && s.remote == nil { return .failure }
    return rate(value(s))
  }
  public func readings(_ samples: [Sample]) -> [Double?] {
    let values = samples.compactMap(value)
    let latest = samples.last.flatMap(value)
    let mean: Double? = values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    return [latest, mean, self == .wifi ? values.min() : values.max()]
  }
}

public struct Monitor {
  public let recent: [Sample]
  private let knownSilentRouter: Bool
  /// Pass `silentRouter` when this network's gateway is already known to be silent.
  public init(
    _ samples: [Sample], now: Date = Date(), paused: Bool = false, silentRouter: Bool = false
  ) {
    knownSilentRouter = silentRouter
    var limit = now
    var reversed = [Sample]()
    if !paused {
      for s in samples.suffix(5).reversed() {
        guard s.active, (0...90).contains(limit.timeIntervalSince(s.time)) else { break }
        reversed.append(s)
        limit = s.time
      }
    }
    recent = reversed.reversed()
  }
  public func lamp(_ z: Zone) -> Lamp { recent.last.map(z.lamp) ?? .unknown }
  /// Many managed networks drop pings to the gateway while the internet works.
  /// Display only. Recovery and switching rules never use this.
  public var routerSilent: Bool {
    guard let last = recent.last, last.local == nil else { return false }
    let tail = recent.suffix(3)
    return knownSilentRouter
      || (tail.count == 3 && tail.allSatisfy { $0.local == nil }
        && tail.contains { $0.remote != nil })
  }
  /// Every reading is known, apart from a gateway that never answers.
  public var measured: Bool {
    Zone.allCases.allSatisfy { lamp($0) != .unknown || ($0 == .router && routerSilent) }
  }
  public func count(_ color: Lamp) -> Int { Zone.allCases.filter { lamp($0) == color }.count }
  public func repeated(_ z: Zone) -> Bool {
    lamp(z) >= .caution && recent.filter { z.lamp($0) >= .caution }.count >= 3
  }

}

/// Wi-Fi names whose gateway stayed silent, so rejoining or roaming needs no new wait.
/// Kept in memory only, and forgotten once that gateway answers three checks in a row.
/// A single answer is common while moving between access points of a managed network.
public struct SilentRouters {
  /// Consecutive answers seen from each gateway that is known to be silent.
  private var answers = [String: Int]()
  public init() {}
  public func contains(_ name: String?) -> Bool { name.map { answers[$0] != nil } ?? false }
  public mutating func observe(_ name: String?, _ monitor: Monitor) {
    guard let name, let last = monitor.recent.last else { return }
    if last.local != nil {
      guard let count = answers[name] else { return }
      answers[name] = count < 2 ? count + 1 : nil
    } else if answers[name] != nil || monitor.routerSilent {
      answers[name] = 0
    }
  }
}

public enum Transition: Equatable {
  case opened
  case recovered(Int)
}
public struct Incident: Codable {
  public private(set) var started: Date?
  public init() {}
  public mutating func observe(_ sample: Sample, scheduled: Bool) -> Transition? {
    guard scheduled, sample.active else { return nil }
    if sample.remote == nil {
      guard started == nil else { return nil }
      started = sample.time
      return .opened
    }
    guard let start = started else { return nil }
    started = nil
    return .recovered(max(0, Int(sample.time.timeIntervalSince(start))))
  }
}

extension Monitor {
  /// Display-only scale for the latest scheduled reading, independent of latency.
  public var signalArcs: Int {
    guard let dbm = recent.last?.dbm else { return 0 }
    if dbm < -70 { return 1 }
    return dbm >= -60 ? 3 : 2
  }
}
