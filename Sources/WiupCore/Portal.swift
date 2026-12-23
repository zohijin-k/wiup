import Foundation

public enum PortalEvidence: Equatable, Sendable {
  case clear, intercepted, unknown
  // Examine only the fixed probe's bounded response. Never trust, retain or follow a Location URL.
  public static func inspect(_ data: Data) -> Self {
    let response = String(decoding: data.prefix(8192), as: UTF8.self).lowercased()
    guard let boundary = response.range(of: "\r\n\r\n") else { return .unknown }
    let headers = response[..<boundary.lowerBound].components(separatedBy: "\r\n")
    let fields = headers[0].split(separator: " ")
    guard fields.count >= 2, fields[0] == "http/1.1" || fields[0] == "http/1.0",
      let code = Int(fields[1])
    else { return .unknown }
    if code == 511
      || ([301, 302, 303, 307, 308].contains(code)
        && headers.dropFirst().contains(where: { $0.hasPrefix("location:") }))
    {
      return .intercepted
    }
    guard code == 200 else { return .unknown }
    let body = response[boundary.upperBound...]
    if body.contains("<body>success</body>") { return .clear }
    return body.contains("<form")
      || (body.contains("<html")
        && (body.contains("login") || body.contains("sign in") || body.contains("로그인")))
      ? .intercepted : .unknown
  }
}

public struct PortalCheck {
  public init() {}
  private var key: ReconnectGrant?
  private var at: Date?
  private var hits = 0
  private var held = false
  public mutating func observe(
    _ evidence: PortalEvidence, key current: ReconnectGrant?, at time: Date
  ) -> Bool {
    // One timed-out probe cannot prove the login was completed. Keep the
    // existing episode for one interval, never across a change of access point.
    if evidence == .unknown, hits >= 2, !held, let current, key == current,
      let at, (20...90).contains(time.timeIntervalSince(at))
    {
      held = true
      return true
    }
    held = false
    guard let current, evidence == .intercepted else {
      self = Self()
      return false
    }
    if current != key || at.map({ !(20...90).contains(time.timeIntervalSince($0)) }) == true {
      hits = 0
    }
    at = time
    key = current
    hits += 1
    return hits >= 2
  }
}
