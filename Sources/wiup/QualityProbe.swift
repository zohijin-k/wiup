import Darwin
import Foundation
import WiupCore

enum QualityProbe {
  // Bound outstanding lookups even if the system resolver outlives our deadline.
  private static let available = DispatchSemaphore(value: 1)
  private final class Lookup: @unchecked Sendable {
    let done = DispatchSemaphore(value: 0)
    var elapsed: Double?
    func run() {
      defer {
        done.signal()
        QualityProbe.available.signal()
      }
      var hints = addrinfo()
      hints.ai_family = AF_UNSPEC
      hints.ai_socktype = SOCK_STREAM
      var result: UnsafeMutablePointer<addrinfo>?
      let start = DispatchTime.now().uptimeNanoseconds
      let status = getaddrinfo("example.com.", nil, &hints, &result)
      let duration = DispatchTime.now().uptimeNanoseconds - start
      if let result {
        freeaddrinfo(result)
        if status == 0 { elapsed = Double(duration) / 1_000_000 }
      }
    }
  }

  static func measure(device: String, tcpReached: Bool) -> Quality {
    let lookup = Lookup()
    let started = available.wait(timeout: .now()) == .success
    let deadline = DispatchTime.now() + 1.5
    if started { DispatchQueue.global(qos: .utility).async { lookup.run() } }
    let data = Command.read(
      "/sbin/ping",
      ["-n", "-b", device, "-c", "5", "-i", "0.25", "-W", "1000", "-t", "3", "1.1.1.1"], limit: 4,
      keepPingSummary: true)
    let ms = started && lookup.done.wait(timeout: deadline) == .success ? lookup.elapsed : nil
    return Quality(
      echoes: EchoSeries(String(decoding: data, as: UTF8.self)),
      lookupMS: ms.flatMap { $0 <= 1500 ? $0 : nil }, tcpReached: tcpReached)
  }
}
