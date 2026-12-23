import Foundation

/// References only receipts started under a single authorization. The owning
/// journal drops the references whenever that authorization is changed.
public struct RetryHistory: Codable, Equatable, Sendable {
  private var ids: [UUID] = []
  public init() {}
  public mutating func track(_ receipt: Impact) {
    guard receipt.result == .checking, receipt.followUp == .pending,
      receipt.origin == .reconnect || receipt.origin == .automatic,
      !ids.contains(receipt.id)
    else { return }
    ids.insert(receipt.id, at: 0)
    ids = Array(ids.prefix(100))
  }

  /// A sustained result breaks a streak. Missing evidence has no vote.
  public func adjustment(for origin: Impact.Origin, in receipts: [Impact], at now: Date) -> Date? {
    guard origin == .reconnect || origin == .automatic else { return nil }
    let eligible = Set(ids.prefix(100))
    var seen = Set<UUID>()
    let week: TimeInterval = 7 * 86400
    let recent = receipts.prefix(100).filter {
      eligible.contains($0.id) && $0.origin == origin
        && (0..<week).contains(now.timeIntervalSince($0.time))
        && ($0.followUp == .sustained || $0.followUp == .noGain)
    }.sorted { $0.time > $1.time }.filter { seen.insert($0.id).inserted }
    guard recent.count >= 2, recent[0].followUp == .noGain, recent[1].followUp == .noGain
    else { return nil }
    let duration: TimeInterval = origin == .automatic ? 72 * 3600 : 24 * 3600
    let end = min(
      recent[0].time.addingTimeInterval(duration), recent[1].time.addingTimeInterval(week))
    return now < end ? end : nil
  }
}
