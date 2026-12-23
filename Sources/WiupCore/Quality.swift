import Foundation

/// The extra ping series always uses one destination, even when the reachability
/// check falls back to a different host. A failed process isn't packet loss.
public struct EchoSeries: Codable, Equatable, Sendable {
  public let sent: Int
  public let received: Int
  public let variation: Double
  public let pairs: Int
  public let medianMS: Double?
  public let peakMS: Double?
  /// Only count missing sequences bracketed by two actual replies.
  public let gap: Int?
  public var loss: Double { Double(sent - received) * 100 / Double(sent) }
  public var jitter: Double? { pairs == 0 ? nil : variation / Double(pairs) }

  public init?(_ output: String) {
    let lines = output.split(whereSeparator: \.isNewline)
    guard let stats = lines.first(where: { $0.contains("packets transmitted,") }) else {
      return nil
    }
    let fields = stats.split(separator: " ")
    guard fields.count >= 6, let sent = Int(fields[0]), sent == 5,
      let received = Int(fields[3]), (0...sent).contains(received),
      fields[4].hasPrefix("packet"), fields[5].hasPrefix("received")
    else { return nil }
    var delays = [Int: Double]()
    for line in lines where line.contains("icmp_seq=") {
      let chunks = line.split(separator: " ")
      guard let seq = chunks.first(where: { $0.hasPrefix("icmp_seq=") }),
        let index = Int(seq.dropFirst(9)), (0..<sent).contains(index),
        let value = chunks.first(where: { $0.hasPrefix("time=") }),
        let delay = Double(value.dropFirst(5)), delay.isFinite, (0...10000).contains(delay),
        delays[index] == nil
      else { continue }
      delays[index] = delay
    }
    guard delays.count <= received else { return nil }
    var sum = 0.0
    var count = 0
    for i in 1..<sent {
      guard let a = delays[i - 1], let b = delays[i] else { continue }
      count += 1
      sum += abs(b - a)
    }
    let complete = delays.count == received
    medianMS = complete ? QualitySummary.median(Array(delays.values)) : nil
    peakMS = complete ? delays.values.max() : nil
    let order = delays.keys.sorted()
    gap = complete ? zip(order, order.dropFirst()).map { $1 - $0 - 1 }.max() : nil
    self.sent = sent
    self.received = received
    variation = sum
    pairs = count
  }
}

public struct Quality: Codable, Equatable, Sendable {
  public let echoes: EchoSeries?
  public let lookupMS: Double?
  public let tcpReached: Bool
  public init(echoes: EchoSeries?, lookupMS: Double?, tcpReached: Bool = false) {
    self.echoes = echoes
    self.lookupMS = lookupMS
    self.tcpReached = tcpReached
  }
}

public struct QualitySummary: Codable, Equatable, Sendable {
  public let latency: Double?
  public let loss: Double?
  public let jitter: Double?
  public let dns: Double?
  public let sent: Int
  public let count: Int
  public let replies: Int
  public let rttCount: Int

  public init(_ samples: [Sample]) {
    let rows = samples.filter(\.active)
    let echoes = rows.compactMap { $0.quality?.echoes }
    let packets = echoes.reduce(0) { $0 + $1.sent }
    let received = echoes.reduce(0) { $0 + $1.received }
    let pairs = echoes.reduce(0) { $0 + $1.pairs }
    sent = packets
    count = rows.count
    replies = rows.filter(\.reachable).count
    rttCount = rows.compactMap(\.remote).count
    latency = Self.median(rows.compactMap(\.remote))
    dns = Self.median(rows.compactMap { $0.quality?.lookupMS })
    loss = packets > 0 ? 100 * Double(packets - received) / Double(packets) : nil
    jitter = pairs > 0 ? echoes.reduce(0.0) { $0 + $1.variation } / Double(pairs) : nil
  }
  static func median(_ numbers: [Double]) -> Double? {
    guard !numbers.isEmpty else { return nil }
    let sorted = numbers.sorted()
    return (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
  }
}

extension Sample {
  public var reachable: Bool {
    remote != nil || quality?.tcpReached == true || (quality?.echoes?.received ?? 0) > 0
  }
}
