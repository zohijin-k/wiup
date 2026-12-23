import Foundation

/// The only authorized direction. Discard the pair on place deletion; never
/// infer a new radio from an SSID on the execution path.
public struct QualityPair: Codable, Equatable, Sendable {
  public let source: ReconnectGrant
  public let target: ReconnectGrant
  public init?(_ rules: Rules, book: PlaceBook) {
    guard rules.valid, rules.mode == .automatic, let source = Self.unique(rules.source, book),
      let target = Self.unique(rules.target, book)
    else { return nil }
    self.source = source
    self.target = target
  }
  private static func unique(_ name: String, _ book: PlaceBook) -> ReconnectGrant? {
    let matches = book.items.filter { $0.key.name == name }
    guard matches.count == 1, let place = matches.first, place.personal,
      book.usesDefault(place.key, name: name)
    else { return nil }
    return place.key
  }
  public func matches(targetRadios: [String?], signal: Int, other: Int) -> Bool {
    !targetRadios.isEmpty
      && targetRadios.allSatisfy { ReconnectGrant(name: target.name, accessPoint: $0) == target }
      && (-120 ... -76).contains(signal) && (-70 ... -1).contains(other)
      && other - signal >= SignalComparison.minimumGain
  }
  public static func wirelessDelay(_ s: Sample) -> Bool {
    guard s.active, let dbm = s.dbm, (-120 ... -76).contains(dbm), let local = s.local, local > 80,
      let remote = s.remote, remote > 0, remote <= 60000
    else { return false }
    return true
  }
}

public struct ChoicePolicy {
  public enum Decision: Equatable { case stay, checking, protect, insufficient, consider }
  private var last: (QualityPair, Date, ByteCount)?
  private var delays: [Double] = []
  public init() {}
  public mutating func observe(
    _ s: Sample, key: ReconnectGrant?, pair: QualityPair?, book: PlaceBook,
    allowed: Bool, idleAudio: Bool, bytes: ByteCount?, lastAction: Date?, holdUntil: Date?
  ) -> Decision {
    guard let pair, allowed, key == pair.source, s.active, s.quality != nil, let bytes,
      let place = book[pair.target], book[pair.source]?.personal == true, place.personal,
      book.usesDefault(key, name: pair.source.name),
      book.usesDefault(pair.target, name: pair.target.name),
      lastAction.map({ s.time.timeIntervalSince($0) >= Policy.cooldown }) ?? true,
      holdUntil.map({ s.time >= $0 }) ?? true
    else {
      self = Self()
      return .stay
    }
    if let last, last.0 == pair, (0..<20).contains(s.time.timeIntervalSince(last.1)) {
      return .stay
    }
    defer { last = (pair, s.time, bytes) }
    guard QualityPair.wirelessDelay(s), let remote = s.remote else {
      delays = []
      return .stay
    }
    guard let last, last.0 == pair, (20...90).contains(s.time.timeIntervalSince(last.1)), idleAudio,
      Self.quiet(last.2, bytes)
    else {
      delays = []
      return .protect
    }
    delays = Array((delays + [remote]).suffix(3))
    guard delays.count == 3, let current = QualitySummary.median(delays) else { return .checking }
    delays = []
    let stats = place.stats(s.time, within: 86400)
    guard let recent = stats.last, (0...86400).contains(s.time.timeIntervalSince(recent)),
      stats.reliable, stats.replies * 100 >= 95 * stats.count, let other = stats.rawMedian,
      current - other >= max(5, 0.2 * current)
    else { return .insufficient }
    return .consider
  }
  // One scheduled interval. A reset, wrap or unknown counter cannot prove idleness.
  static func quiet(_ a: ByteCount, _ b: ByteCount) -> Bool {
    b.down >= a.down && b.up >= a.up && b.down - a.down < 131072 && b.up - a.up < 131072
  }
}

/// Keep the short receipt and the five-minute outcome separate. A break in
/// coverage cannot be reported as sustained improvement.
public struct ActionReview {
  public typealias Result = Impact.FollowUp
  public let id: UUID
  public let qualitySwitch: Bool
  private let start: Date
  private let target: ReconnectGrant
  private let before: QualitySummary
  private var last: Date?
  private var initial = false
  private var recovery = false
  private var previousIssue: Impact.Finding?
  public private(set) var finding: Impact.Finding?
  private var terminal: Result?
  public init(target: ReconnectGrant, receipt: Impact, qualitySwitch: Bool = false) {
    self.target = target
    self.qualitySwitch = qualitySwitch
    id = receipt.id
    start = receipt.time
    before = receipt.before
  }
  public mutating func observe(_ sample: Sample, key: ReconnectGrant?, receipt: Impact?) -> Result {
    if let terminal { return terminal }
    let result = evaluate(sample, key: key, receipt: receipt)
    if result != .pending { terminal = result }
    return result
  }
  private mutating func evaluate(_ sample: Sample, key: ReconnectGrant?, receipt: Impact?) -> Result
  {
    let elapsed = sample.time.timeIntervalSince(start)
    guard key == target, sample.active, let echoes = sample.quality?.echoes,
      echoes.sent == 5, (0...390).contains(elapsed)
    else { return .interrupted }
    let dt = sample.time.timeIntervalSince(last ?? start)
    guard (0...90).contains(dt) else { return .interrupted }
    if last != nil && dt < 20 { return .pending }
    last = sample.time
    if !initial {
      guard let receipt, receipt.id == id, receipt.result != .interrupted else {
        return .interrupted
      }
      if receipt.result == .checking { return .pending }
      guard receipt.before.count == 3, receipt.before.sent == 15, receipt.after.sent == 15,
        receipt.after.count == 3, receipt.after.rttCount == 3,
        let loss = receipt.after.loss, let previousLoss = before.loss
      else { return .interrupted }
      recovery = !qualitySwitch && receipt.result == .recovered && before.replies == 0
      guard recovery || receipt.reductionMS != nil else {
        finding = .initial
        return .noGain
      }
      guard loss <= (recovery ? 0 : previousLoss) else {
        finding = .initialLoss
        return .noGain
      }
      initial = true
    }
    let slow =
      sample.remote.map { ms in
        if ms > 150 { return true }
        if recovery { return false }
        guard let baseline = before.latency else { return true }
        return baseline - ms < max(5, baseline * 0.2)
      } ?? true
    let loss = echoes.loss > (recovery ? 0 : (before.loss ?? 0))
    // Prefer the local observation when several symptoms occur together.
    // Two different symptoms still end the review but do not establish a pattern.
    let issue: Impact.Finding?
    if (sample.local ?? 81) > 80 {
      issue = .router
    } else if loss {
      issue = .loss
    } else if slow {
      issue = .latency
    } else {
      issue = nil
    }
    if let previousIssue, let issue {
      finding = previousIssue == issue ? issue : .mixed
      return .noGain
    }
    previousIssue = issue
    return elapsed >= 300 && issue == nil ? .sustained : .pending
  }
}

/// Compatibility for callers that only audit authorized quality switches.
public struct ChoiceReview {
  public typealias Result = Impact.FollowUp
  public let pair: QualityPair
  private var review: ActionReview
  public var id: UUID { review.id }
  public init(pair: QualityPair, receipt: Impact) {
    self.pair = pair
    review = ActionReview(target: pair.target, receipt: receipt, qualitySwitch: true)
  }
  public mutating func observe(_ sample: Sample, key: ReconnectGrant?, receipt: Impact?) -> Result {
    review.observe(sample, key: key, receipt: receipt)
  }
}
