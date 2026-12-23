import Foundation

/// One explicit grant for an existing association. Neither identifier is a credential.
public struct ReconnectGrant: Codable, Equatable, Sendable, Identifiable {
  public let name: String
  public let id: String
  public init?(name: String?, accessPoint: String?) {
    guard let name, Rules.validName(name), let accessPoint,
      accessPoint.range(of: #"^([a-fA-F0-9]{2}:){5}[a-fA-F0-9]{2}$"#, options: .regularExpression)
        != nil,
      !["00:00:00:00:00:00", "ff:ff:ff:ff:ff:ff"].contains(accessPoint.lowercased())
    else { return nil }
    self.name = name
    id = accessPoint.lowercased()
  }
}

public struct ReconnectPolicy {
  private var last: Date?
  private var healthy: Date?
  private var previous: ReconnectGrant?
  private var misses = 0
  public init() {}

  public static func quiet(before: ByteCount, after: ByteCount?) -> Bool {
    guard let after, after.down >= before.down, after.up >= before.up else { return false }
    return after.down - before.down < 32768 && after.up - before.up < 32768
  }

  public static func localOutage(_ s: Sample) -> Bool {
    guard s.active, let signal = s.dbm, (-70 ... -1).contains(signal),
      let q = s.quality, let series = q.echoes
    else { return false }
    return s.local == nil && !s.reachable && series.sent == 5 && series.received == 0
  }

  /// A known working association must deteriorate in this session. Never use a
  /// missing route, a failed probe process or an unavailable SSID as evidence.
  public mutating func eligible(
    _ link: Link, accessPoint: String?, grant: ReconnectGrant?,
    blocked: Bool, routerResponded: Bool, lastAction: Date?, requireExtraChecks: Bool = false
  ) -> Bool {
    let s = link.sample
    guard !blocked, let grant, s.active,
      ReconnectGrant(name: link.name, accessPoint: accessPoint) == grant
    else {
      self = Self()
      return false
    }
    if previous != grant || last.map({ !(20...90).contains(s.time.timeIntervalSince($0)) }) == true
    {
      self = Self()
    }
    previous = grant
    last = s.time
    if s.local != nil && s.remote != nil { healthy = s.time }
    guard !routerResponded, Self.localOutage(s), let healthy,
      (0...900).contains(s.time.timeIntervalSince(healthy)),
      lastAction.map({ s.time.timeIntervalSince($0) >= Policy.cooldown }) ?? true
    else {
      misses = 0
      return false
    }
    misses += 1
    guard misses >= (requireExtraChecks ? 5 : 3) else { return false }
    self = Self()
    return true
  }
}

public protocol ReconnectAdapter {
  func readyToReconnect(_ grant: ReconnectGrant) -> Bool
  func stillAssociated(_ grant: ReconnectGrant) -> Bool
  func rejoin(_ grant: ReconnectGrant, started: () -> Void) -> Bool
  func verifyRejoin() -> Link
}

public enum Reconnect {
  public static func run(
    _ grant: ReconnectGrant, adapter: ReconnectAdapter,
    reserve: () -> Bool, started: () -> Void
  ) -> Outcome {
    guard adapter.readyToReconnect(grant) else { return .unavailable }
    guard adapter.stillAssociated(grant), reserve(), adapter.stillAssociated(grant) else {
      return .cancelled
    }
    guard adapter.rejoin(grant, started: started) else { return .cancelled }
    var passes = 0
    for _ in 0..<3 {
      let link = adapter.verifyRejoin()
      if let name = link.name, name != grant.name { return .cancelled }
      if link.name == grant.name && link.sample.active && link.sample.remote != nil {
        passes += 1
        if passes == 2 { return .changed }
      } else {
        passes = 0
      }
    }
    return .failed
  }
}
