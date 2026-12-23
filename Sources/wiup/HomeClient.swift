import Darwin
import Foundation
import WiupCore

/// Read only the WAN status and aggregate counters advertised by the Wi-Fi gateway.
/// Never log the XML, device identifiers, interface addresses, or network names.
enum HomeClient {
  struct Report: Sendable {
    let router: HomeRouter
    let reading: HomeReading
  }
  enum Failure: Error { case noRoute, away, notAvailable, wrongDevice }
  private static let configuration = "urn:schemas-upnp-org:service:WANCommonInterfaceConfig:1"
  private static let connection = "urn:schemas-upnp-org:service:WANIPConnection:1"
  private enum Query: String {
    case status = "GetStatusInfo"
    case received = "GetTotalBytesReceived"
    case sent = "GetTotalBytesSent"
    var path: String { self == .status ? "/ctl/IPConn" : "/ctl/CmnIfCfg" }
    var service: String { self == .status ? connection : configuration }
  }
  private static func discover(_ gateway: String, device: String) -> UInt16? {
    guard HomeRouter.isPrivate(gateway) else { return nil }
    let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    var index = if_nametoindex(device)
    var timeout = timeval(tv_sec: 1, tv_usec: 0)
    guard index != 0,
      setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &index, socklen_t(MemoryLayout.size(ofValue: index)))
        == 0,
      setsockopt(
        fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout))) == 0
    else { return nil }
    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = UInt16(1900).bigEndian
    guard inet_pton(AF_INET, gateway, &addr.sin_addr) == 1 else { return nil }
    // Connect the datagram socket to the current gateway only. No LAN broadcast.
    let ok = withUnsafePointer(to: &addr) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
    let request =
      "M-SEARCH * HTTP/1.1\r\nHOST: \(gateway):1900\r\nMAN: \"ssdp:discover\"\r\nMX: 1\r\nST: urn:schemas-upnp-org:device:InternetGatewayDevice:1\r\n\r\n"
    guard ok == 0,
      request.withCString({ send(fd, $0, request.utf8.count, 0) }) == request.utf8.count
    else { return nil }
    var response = [UInt8](repeating: 0, count: 4096)
    let count = response.withUnsafeMutableBytes { recv(fd, $0.baseAddress, $0.count, 0) }
    guard count > 0 && count < response.count else { return nil }
    return HomeRouter.port(
      in: String(decoding: response.prefix(count), as: UTF8.self), gateway: gateway)
  }

  static func xml(_ data: Data) -> XMLDocument? {
    guard !data.isEmpty, data.count <= 65536, !data.contains(0),
      let text = String(data: data, encoding: .utf8), !text.contains("<!")
    else { return nil }
    return try? XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
  }
  static func macCount(_ device: String) -> ByteCount? {
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0, let first = list else { return nil }
    defer { freeifaddrs(first) }
    var cursor: UnsafeMutablePointer<ifaddrs>? = first
    while let current = cursor {
      let item = current.pointee
      if item.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
        String(cString: item.ifa_name) == device,
        let data = item.ifa_data?.assumingMemoryBound(to: if_data.self)
      {
        return ByteCount(UInt64(data.pointee.ifi_ibytes), UInt64(data.pointee.ifi_obytes))
      }
      cursor = item.ifa_next
    }
    return nil
  }

  static func read(_ paired: HomeRouter?, expected: String, rules: Rules) throws -> Report {
    let adapter = MacAdapter()
    guard let (device, gateway) = adapter.homeRoute(), HomeRouter.isPrivate(gateway),
      adapter.current() == expected
    else { throw Failure.noRoute }
    if let paired, !paired.matches(expected, gateway: gateway) { throw Failure.away }
    let result = try inspect(
      device: device, gateway: gateway, paired: paired, expected: expected, rules: rules)
    guard adapter.current() == expected, let current = adapter.homeRoute(),
      current == (device, gateway)
    else { throw Failure.away }
    return result
  }

  static func checkCurrent() throws -> HomeReading {
    guard let (device, gateway) = MacAdapter().homeRoute() else { throw Failure.noRoute }
    return try inspect(device: device, gateway: gateway, paired: nil, expected: "", rules: Rules())
      .reading
  }
  private static func inspect(
    device: String, gateway: String, paired: HomeRouter?, expected: String, rules: Rules
  ) throws -> Report {
    guard let port = discover(gateway, device: device) else { throw Failure.notAvailable }
    let start = ProcessInfo.processInfo.systemUptime
    func fetch(_ query: Query? = nil) -> XMLDocument? {
      guard ProcessInfo.processInfo.systemUptime - start < 3 else { return nil }
      var args = [
        "-q", "--interface", device, "--noproxy", "*", "--max-time", "1.5",
        "--max-filesize", "65536", "--proto", "=http", "-fsS",
      ]
      if let query {
        let body = """
          <?xml version="1.0"?>
          <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body><u:\(query.rawValue) xmlns:u="\(query.service)"></u:\(query.rawValue)></s:Body></s:Envelope>
          """
        args += [
          "-H", "Content-Type: text/xml; charset=\"utf-8\"", "-H",
          "SOAPAction: \"\(query.service)#\(query.rawValue)\"", "--data-binary", body,
        ]
      }
      args.append("http://\(gateway):\(port)" + (query?.path ?? "/rootDesc.xml"))
      return xml(Command.read("/usr/bin/curl", args, limit: 2))
    }
    guard let root = fetch(), let info = description(root) else { throw Failure.notAvailable }
    if let paired, paired.identifier != info.id || paired.model != info.model {
      throw Failure.wrongDevice
    }
    let router =
      paired
      ?? HomeRouter(
        gateway: gateway, identifier: info.id, model: info.model, current: expected, rules: rules)
    guard let result = fetch(.status), let status = result.first("NewConnectionStatus") else {
      throw Failure.notAvailable
    }
    let connected: Bool? = status == "Connected" ? true : status == "Disconnected" ? false : nil
    let uptime = result.first("NewUptime").flatMap(UInt64.init)
    var bytes: ByteCount?
    if connected == true,
      let down = fetch(.received)?.first("NewTotalBytesReceived").flatMap(UInt64.init),
      let up = fetch(.sent)?.first("NewTotalBytesSent").flatMap(UInt64.init)
    {
      bytes = ByteCount(down, up)
    }
    return Report(
      router: router,
      reading: HomeReading(
        connected: connected, uptime: uptime, total: bytes, mac: macCount(device)))
  }

  static func description(_ doc: XMLDocument) -> (id: String, model: String)? {
    guard let model = doc.first("modelName"),
      model.range(of: #"^ipTIME [A-Za-z0-9 +._-]{1,36}$"#, options: .regularExpression) != nil,
      let id = doc.first("UDN"),
      id.range(of: #"^uuid:[A-Za-z0-9-]{5,80}$"#, options: .regularExpression) != nil
    else { return nil }
    for query in [Query.status, .received] {
      let service =
        "//*[local-name()='service'][*[local-name()='serviceType']='\(query.service)' and *[local-name()='controlURL']='\(query.path)']"
      guard (try? doc.nodes(forXPath: service).count) == 1 else { return nil }
    }
    return (id, model)
  }
}

extension XMLDocument {
  fileprivate func first(_ tag: String) -> String? {
    (try? nodes(forXPath: "//*[local-name()='\(tag)']"))?.first?.stringValue?.trimmingCharacters(
      in: .whitespacesAndNewlines)
  }
}
