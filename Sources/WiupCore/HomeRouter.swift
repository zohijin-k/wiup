import Foundation

/// Local pairing details only. The router ID prevents mistaking another gateway
/// at the same address for this home. UPnP does not authenticate devices.
public struct HomeRouter: Codable, Equatable, Sendable {
  public let gateway: String
  public let identifier: String
  public let model: String
  public let networks: [String]

  public init(gateway: String, identifier: String, model: String, current: String, rules: Rules) {
    self.gateway = gateway
    self.identifier = identifier
    self.model = model
    self.networks =
      rules.valid && [rules.source, rules.target].contains(current)
      ? [rules.source, rules.target] : [current]
  }
  public func matches(_ name: String?, gateway: String) -> Bool {
    guard let name else { return false }
    return self.gateway == gateway && networks.contains(name)
  }

  public static func isPrivate(_ address: String) -> Bool {
    let pieces = address.components(separatedBy: ".").compactMap { n -> UInt8? in
      guard let value = UInt8(n), String(value) == n else { return nil }
      return value
    }
    guard pieces.count == 4, address == pieces.map({ String($0) }).joined(separator: ".") else {
      return false
    }
    return pieces[0] == 10 || (pieces[0] == 192 && pieces[1] == 168)
      || (pieces[0] == 172 && (16...31).contains(pieces[1]))
  }

  /// Only the fixed ipTIME description and service paths are supported.
  /// Never follow a URL provided by an untrusted discovery response.
  public static func port(in reply: String, gateway: String) -> UInt16? {
    guard isPrivate(gateway), reply.hasPrefix("HTTP/1.1 200 ") else { return nil }
    let prefix = "http://\(gateway):"
    let locations = reply.components(separatedBy: "\r\n").filter {
      $0.lowercased().hasPrefix("location:")
    }
    guard locations.count == 1, let line = locations.first else { return nil }
    let url = line.dropFirst(9).trimmingCharacters(in: .whitespaces)
    guard url.hasPrefix(prefix), url.hasSuffix("/rootDesc.xml") else { return nil }
    let digits = url.dropFirst(prefix.count).dropLast("/rootDesc.xml".count)
    guard let port = UInt16(digits), port >= 1024, String(port) == digits else { return nil }
    return port
  }
}

public struct ByteCount: Equatable, Sendable {
  public let down: UInt64
  public let up: UInt64
  public init(_ down: UInt64, _ up: UInt64) {
    self.down = down
    self.up = up
  }
}
public struct Usage: Equatable, Sendable {
  public let down: Double
  public let up: Double
  public init?(previous: ByteCount?, current: ByteCount?, seconds: Double) {
    guard let previous, let current, (2...90).contains(seconds),
      current.down >= previous.down, current.up >= previous.up
    else { return nil }
    down = Double(current.down - previous.down) * 8 / seconds / 1_000_000
    up = Double(current.up - previous.up) * 8 / seconds / 1_000_000
  }
}

public struct HomeReading: Equatable, Sendable {
  public let time: Date
  public let connected: Bool?
  public let uptime: UInt64?
  public let total: ByteCount?
  public let mac: ByteCount?
  public init(
    time: Date = Date(), connected: Bool?, uptime: UInt64?, total: ByteCount?, mac: ByteCount?
  ) {
    self.time = time
    self.connected = connected
    self.uptime = uptime
    self.total = total
    self.mac = mac
  }
}

public struct HomeTraffic: Equatable, Sendable {
  public let latest: HomeReading
  public let seconds: Double
  public let internet: Usage?
  public let mac: Usage?
  public init(_ latest: HomeReading, previous: HomeReading?) {
    self.latest = latest
    let interval = previous.map { latest.time.timeIntervalSince($0.time) } ?? 0
    self.seconds = interval
    let sameSession =
      latest.connected == true && previous?.connected == true
      && (latest.uptime ?? 0) >= (previous?.uptime ?? 0)
    internet =
      sameSession ? Usage(previous: previous?.total, current: latest.total, seconds: interval) : nil
    mac = Usage(previous: previous?.mac, current: latest.mac, seconds: interval)
  }
}

/// A correlation hint, never a cause, capacity estimate or trigger for an alert.
public struct HomeTrend {
  public enum Direction {
    case download, upload
    public var guidance: String {
      switch self {
      case .download: return "집 전체 다운로드가 늘면서 인터넷 응답도 느려졌어요. 큰 파일을 받는 중이라면 잠시 멈춰 보세요."
      case .upload: return "집 전체 업로드가 늘면서 인터넷 응답도 느려졌어요. 사진 백업이나 파일 전송 중이라면 잠시 멈춰 보세요."
      }
    }
  }
  private var baseline: [(Date, Usage)] = []
  private var previous: Direction?
  private var time: Date?
  public private(set) var hint: Direction?
  public init() {}
  public mutating func observe(_ sample: Sample, usage: Usage?) {
    if let time, !(20...90).contains(sample.time.timeIntervalSince(time)) { self = Self() }
    time = sample.time
    hint = nil
    baseline.removeAll { sample.time.timeIntervalSince($0.0) > 900 }
    guard sample.active, let usage, let local = sample.local, local <= 80,
      let remote = sample.remote
    else {
      previous = nil
      return
    }
    guard remote > 150 else {
      baseline.append((sample.time, usage))
      previous = nil
      return
    }
    guard baseline.count >= 5 else {
      previous = nil
      return
    }
    let mid = baseline.count / 2
    let up = baseline.map { $0.1.up }.sorted()[mid]
    let down = baseline.map { $0.1.down }.sorted()[mid]
    let direction: Direction? =
      usage.up >= max(2, 3 * up) ? .upload : usage.down >= max(10, 3 * down) ? .download : nil
    if direction == previous { hint = direction }
    previous = direction
  }
}
