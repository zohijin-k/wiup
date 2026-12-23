import CoreFoundation
import Foundation

public struct Speed: Codable, Equatable, Sendable {
  public let time: Date
  public let down: Double
  public let up: Double
  public let rpm: Double?
  public let idleHTTP: Double?
  public let loadedHTTP: Double?
  public init(
    time: Date = Date(), down: Double, up: Double, rpm: Double? = nil, idleHTTP: Double? = nil,
    loadedHTTP: Double? = nil
  ) {
    self.rpm = rpm
    self.idleHTTP = idleHTTP
    self.loadedHTTP = loadedHTTP
    self.time = time
    self.down = down
    self.up = up
  }
}

public enum Parsing {
  public static func ping(_ text: String) -> Double? {
    guard let line = text.components(separatedBy: " = ").last, line != text else { return nil }
    let fields = line.split(separator: "/")
    guard fields.count >= 3, let value = Double(fields[1]), value.isFinite, value >= 0 else {
      return nil
    }
    return value
  }
  public static func speed(_ data: Data, interface: String? = nil) -> Speed? {
    guard let map = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      return nil
    }
    if let interface, let reported = map["interface_name"] as? String, interface != reported {
      return nil
    }
    if let error = map["error_code"], (error as? NSNumber)?.doubleValue != 0 { return nil }
    func valid(_ value: Any?) -> Double? {
      guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
        n.doubleValue.isFinite, n.doubleValue > 0, n.doubleValue <= 1e14
      else { return nil }
      return n.doubleValue
    }
    func latency(_ field: String) -> Double? {
      let raw = map[field]
      let values = (raw as? [Any])?.compactMap(valid) ?? [valid(raw)].compactMap { $0 }
      return QualitySummary.median(values.filter { $0 <= 60000 })
    }
    guard let down = valid(map["dl_throughput"]), let up = valid(map["ul_throughput"]) else {
      return nil
    }
    // Compare HTTP/2 request/response on both sides. Do not subtract a TCP RTT from an HTTP time.
    return Speed(
      down: down / 1e6, up: up / 1e6, rpm: valid(map["responsiveness"]),
      idleHTTP: latency("il_h2_req_resp"), loadedHTTP: latency("lud_foreign_h2_req_resp"))
  }
}
