import Foundation

/// Users register individual radios. An SSID shared by several venues is not a place.
public struct Place: Codable, Equatable, Identifiable, Sendable {
  public enum Mode: String, Codable, Sendable { case standard, observe, backup }
  public let key: ReconnectGrant
  public var id: String { key.id }
  public var label: String
  public let personal: Bool
  public private(set) var mode: Mode = .standard
  public private(set) var target: ReconnectGrant?
  private var points: [Point] = []
  private var baselineSince: Date?
  public fileprivate(set) var securityFloor: WiFiSecurity?
  private var measurements: [Speed]?
  public var latestTest: Speed? { measurements?.last }
  public func comparison(for speed: Speed) -> SpeedComparison {
    SpeedComparison(speed, previous: measurements ?? [])
  }
  fileprivate mutating func addTest(_ speed: Speed) {
    let previous = (measurements ?? []).filter {
      $0.time < speed.time && speed.time.timeIntervalSince($0.time) <= 604800
    }
    measurements = Array((previous + [speed]).suffix(6))
  }
  public func reference(before now: Date) -> ReferenceLatency {
    let rows = points.filter { p in
      p.online && p.excluded != true && p.at < now && p.at >= (baselineSince ?? .distantPast)
        && now.timeIntervalSince(p.at) <= 604800 && (0...60000).contains(p.ms ?? -1)
    }
    return ReferenceLatency(
      rows.compactMap(\.ms),
      span: rows.first.map { rows.last?.at.timeIntervalSince($0.at) ?? 0 } ?? 0)
  }
  private struct Point: Codable, Equatable, Sendable {
    let at: Date
    let ms: Double?
    let online: Bool
    var excluded: Bool?
    var duration: Double?
    var delayed: Bool?
  }
  public init(key: ReconnectGrant, label: String, personal: Bool) {
    self.key = key
    self.personal = personal
    self.label = label
  }
  public mutating func configure(_ mode: Mode, target: ReconnectGrant? = nil) {
    self.mode = mode
    self.target = mode == .backup ? target : nil
  }
  public mutating func clear() {
    points = []
    measurements = nil
    baselineSince = nil
  }
  public mutating func expire(_ now: Date) {
    measurements?.removeAll { now.timeIntervalSince($0.time) > 604800 }
    points.removeAll { now.timeIntervalSince($0.at) > 7 * 86400 }
  }
  public mutating func record(
    _ link: Link, key: ReconnectGrant?, portal: Bool, exclude: Bool = false, restart: Bool = false,
    continuous: Bool = false, delayed: Bool = false, opened: Bool = false
  ) {
    let s = link.sample
    guard self.key == key, self.key.name == link.name, s.active, s.quality != nil else { return }
    guard points.last.map({ s.time.timeIntervalSince($0.at) >= 20 }) ?? true else { return }
    expire(s.time)
    if restart { baselineSince = s.time }
    let interval = points.last.map { s.time.timeIntervalSince($0.at) }
    let duration = continuous ? interval.flatMap { (20...90).contains($0) ? $0 : nil } : nil
    // The third high reading confirms the two preceding intervals.
    if opened && points.count >= 2 && duration != nil && points[points.count - 1].duration != nil {
      points[points.count - 1].delayed = true
      points[points.count - 2].delayed = true
    }
    points.append(
      Point(
        at: s.time, ms: portal ? nil : s.remote, online: !portal && s.reachable,
        excluded: exclude ? true : nil, duration: duration,
        delayed: (delayed || (s.local ?? 0) > 80 || (s.remote ?? 0) > 150) ? true : nil))
    if points.count > 240 { points.removeFirst(points.count - 240) }
  }
  public struct Coverage: Equatable {
    public fileprivate(set) var seconds: Double = 0
    public fileprivate(set) var outage: Double = 0
    public fileprivate(set) var slow: Double = 0
  }
  public func coverage(_ now: Date) -> Coverage {
    var result = Coverage()
    for (previous, current) in zip(points, points.dropFirst()) {
      guard let interval = current.duration, (20...90).contains(interval),
        previous.at >= now.addingTimeInterval(-604800), current.at <= now
      else { continue }
      result.seconds += interval
      if !previous.online {
        result.outage += interval
      } else if previous.delayed == true {
        result.slow += interval
      }
    }
    return result
  }
  public struct Stats: Equatable, Sendable {
    public let count: Int
    public let replies: Int
    public let latencyCount: Int
    let rawMedian: Double?
    public var median: Int? { rawMedian.map { Int($0.rounded()) } }
    public let last: Date?
    public let recent: [Bool]
    public var percent: Int? { count > 0 ? replies * 100 / count : nil }
    public var reliable: Bool {
      latencyCount >= 10 && (percent ?? 0) >= 95 && (rawMedian ?? .infinity) <= 150
    }
  }
  public func stats(_ now: Date, within: TimeInterval = 604800) -> Stats {
    let rows = points.filter {
      (0...max(0, min(604800, within))).contains(now.timeIntervalSince($0.at))
    }
    let values = rows.compactMap(\.ms).filter { (0...60000).contains($0) }.sorted()
    let n = values.count
    let median = n == 0 ? nil : (values[n / 2] + values[(n - 1) / 2]) / 2
    return Stats(
      count: rows.count, replies: rows.filter(\.online).count, latencyCount: n, rawMedian: median,
      last: rows.last?.at, recent: rows.suffix(24).map(\.online))
  }
}

public struct PlaceBook: Codable, Equatable, Sendable {
  public private(set) var items: [Place] = []
  public init() {}
  public subscript(_ key: ReconnectGrant?) -> Place? { items.first { $0.key == key } }
  public var hasBackup: Bool { items.contains { $0.mode == .backup } }
  public func isTarget(_ key: ReconnectGrant) -> Bool { items.contains { $0.target == key } }
  public func targets(for source: Place) -> [Place] {
    guard source.personal, !isTarget(source.key) else { return [] }
    return items.filter { $0.key.name != source.key.name && $0.personal && $0.mode != .backup }
  }
  @discardableResult public mutating func save(_ item: Place) -> Bool {
    guard ReconnectGrant(name: item.key.name, accessPoint: item.id) == item.key,
      !item.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, item.label.count <= 32,
      item.label.rangeOfCharacter(from: .controlCharacters) == nil
    else { return false }
    if item.mode == .backup {
      guard targets(for: item).contains(where: { $0.key == item.target }) else { return false }
    }
    if let i = items.firstIndex(where: { $0.key == item.key }) {
      guard items[i].personal == item.personal else { return false }
      // The editor may have been open across multiple samples.
      items[i].label = item.label
      items[i].configure(item.mode, target: item.target)
    } else {
      guard items.count < 24, !items.contains(where: { $0.id == item.id }) else { return false }
      items.append(item)
    }
    return true
  }
  public mutating func remove(_ key: ReconnectGrant) {
    items.removeAll { $0.key == key }
    for i in items.indices where items[i].target == key { items[i].configure(.observe) }
  }
  // Never enroll an unknown radio or lower the baseline on a later observation.
  public mutating func learnSecurity(_ mode: WiFiSecurity, key: ReconnectGrant?) {
    guard mode.personal, let i = items.firstIndex(where: { $0.key == key && $0.personal }),
      items[i].securityFloor == nil || mode == .wpa3
    else { return }
    items[i].securityFloor = mode
  }

  public mutating func recordTest(_ speed: Speed, key: ReconnectGrant?) {
    guard let index = items.firstIndex(where: { $0.key == key }) else { return }
    items[index].addTest(speed)
  }
  public mutating func clearHistory() { for i in items.indices { items[i].clear() } }
  public mutating func record(
    _ link: Link, key: ReconnectGrant?, portal: Bool, exclude: Bool = false, restart: Bool = false,
    continuous: Bool = false, delayed: Bool = false, opened: Bool = false
  ) {
    for i in items.indices {
      items[i].expire(link.sample.time)
      if items[i].key == key {
        items[i].record(
          link, key: key, portal: portal, exclude: exclude, restart: restart,
          continuous: continuous, delayed: delayed, opened: opened)
      }
    }
  }
  public func usesDefault(_ key: ReconnectGrant?, name: String?) -> Bool {
    // Never silently revert to an SSID-wide switch on an unknown radio of a restricted name.
    if let key, let place = self[key] { return place.mode == .standard && !isTarget(key) }
    return !items.contains { $0.key.name == name && ($0.mode != .standard || isTarget($0.key)) }
  }
}

public struct BackupPlan: Equatable, Sendable {
  public let source: ReconnectGrant
  public let target: ReconnectGrant
  public init?(_ book: PlaceBook, at key: ReconnectGrant?) {
    guard let place = book[key], place.mode == .backup, let target = place.target,
      book.targets(for: place).contains(where: { $0.key == target })
    else { return nil }
    source = place.key
    self.target = target
  }
  public var rules: Rules {
    var r = Rules()
    r.source = source.name
    r.target = target.name
    r.mode = .automatic
    return r
  }
  public static func outage(_ sample: Sample) -> Bool {
    guard sample.active, let dbm = sample.dbm, (-70 ... -1).contains(dbm),
      !sample.reachable, let echoes = sample.quality?.echoes
    else { return false }
    return echoes.sent == 5 && echoes.received == 0
  }
}

/// Automatic metered transfers require a healthy baseline and a fresh series of
/// three complete failures. A full new baseline is required after any attempt.
public struct BackupPolicy {
  private var active: BackupPlan?
  private var last: Date?
  private var good: Date?
  private var misses = 0
  public init() {}
  public mutating func evaluate(_ link: Link, plan: BackupPlan?, blocked: Bool, lastAction: Date?)
    -> BackupPlan?
  {
    let s = link.sample
    guard !blocked, let plan, plan.source.name == link.name, s.active else {
      self = Self()
      return nil
    }
    if active != plan || last.map({ !(20...90).contains(s.time.timeIntervalSince($0)) }) == true {
      self = Self()
    }
    last = s.time
    active = plan
    if s.remote != nil { good = s.time }
    guard BackupPlan.outage(s), let good, (0...900).contains(s.time.timeIntervalSince(good)),
      lastAction.map({ s.time.timeIntervalSince($0) >= Policy.cooldown }) ?? true
    else {
      misses = 0
      return nil
    }
    misses += 1
    guard misses >= 3 else { return nil }
    self = Self()
    return plan
  }
}
