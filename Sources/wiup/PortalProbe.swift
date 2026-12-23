import Foundation
import Network
import WiupCore

/// Plain HTTP is intentional for portal discovery. The probe does not share
/// browser state, send device identifiers, follow redirects or submit forms.
final class PortalProbe: @unchecked Sendable {
  private let connection: NWConnection
  private let done = DispatchSemaphore(value: 0)
  private var buffer = Data()
  private var result = PortalEvidence.unknown
  private let queue = DispatchQueue(label: "wiup.portal")
  private init() {
    let parameters = NWParameters.tcp
    parameters.requiredInterfaceType = .wifi
    connection = NWConnection(host: "captive.apple.com", port: 80, using: parameters)
  }
  static func check() -> PortalEvidence {
    let probe = PortalProbe()
    return withExtendedLifetime(probe) { probe.run() }
  }
  private func run() -> PortalEvidence {
    connection.stateUpdateHandler = { [weak self] state in
      guard let self else { return }
      if case .ready = state {
        let data = Data(
          "GET /hotspot-detect.html HTTP/1.0\r\nHost: captive.apple.com\r\nConnection: close\r\n\r\n"
            .utf8)
        self.connection.send(
          content: data,
          completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            if error != nil {
              self.done.signal()
              return
            }
            self.read()
          })
      }
    }
    connection.start(queue: queue)
    defer { connection.cancel() }
    guard done.wait(timeout: .now() + 2) == .success else { return .unknown }
    return result
  }
  private func read() {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 8192 - buffer.count) {
      [weak self] data, _, complete, error in
      guard let self else { return }
      if let data { self.buffer.append(data) }
      let evidence = PortalEvidence.inspect(self.buffer)
      if evidence != .unknown || complete || error != nil || self.buffer.count >= 8192 {
        self.result = evidence
        self.done.signal()
      } else {
        self.read()
      }
    }
  }
}
