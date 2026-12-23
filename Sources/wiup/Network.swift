import CoreWLAN
import Foundation
import Network
import SystemConfiguration
import WiupCore

enum Command {
  // Run on the sampling queue. Never interpolate user input into a shell.
  static func read(
    _ path: String, _ args: [String], limit: Double = 6, keepPingSummary: Bool = false
  ) -> Data {
    let task = Process()
    let out = Pipe()
    task.executableURL = URL(fileURLWithPath: path)
    task.arguments = args
    task.standardOutput = out
    task.standardError = FileHandle.nullDevice
    task.standardInput = FileHandle.nullDevice
    task.environment = ["LANG": "C", "LC_ALL": "C", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
    do { try task.run() } catch { return Data() }
    let timeout = DispatchWorkItem { if task.isRunning { task.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: timeout)
    let result = out.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    timeout.cancel()
    return task.terminationStatus == 0
      || (keepPingSummary && path == "/sbin/ping" && task.terminationReason == .exit)
      ? result : Data()
  }
  static func text(_ path: String, _ args: [String]) -> String {
    String(decoding: read(path, args), as: UTF8.self)
  }
}

struct Snapshot {
  let link: Link
  let band: String
  let channel: Int
  var wired: Bool? = nil
  var tcpReached = false
  var accessPoint: String?
  var personal = false
  var security: WiFiSecurity?
  var macBytes: ByteCount?
  var burst: BurstLoad?
  var audioIdle = false
  // nil means no probe. An attempted but inconclusive probe is .unknown.
  var portal: PortalEvidence?
  var key: ReconnectGrant? { ReconnectGrant(name: link.name, accessPoint: accessPoint) }
}

enum ComparisonState: Equatable {
  case access, searching
  case failed(String)
  case result(SignalComparison)
}

struct MacAdapter: Adapter {
  var minimumGain: Int? = nil
  var backup: BackupPlan? = nil
  var checkPortals = true
  var selection: SignalComparison? = nil
  var qualityPair: QualityPair? = nil
  var profiles = PlaceBook()
  var expectedSource: ReconnectGrant? = nil
  // Set for the ordinary preferred-network switch. Other paths have their own checks.
  var protectsActivity = false
  var sourceOnline = true
  private var wifi: CWInterface? { CWWiFiClient.shared().interface() }
  private func gateway(_ device: String) -> String? {
    let rows = Command.text("/sbin/route", ["-n", "get", "default"]).split(separator: "\n")
    func value(_ key: String) -> String? {
      rows.compactMap { line -> String? in
        let parts = line.split(whereSeparator: { $0.isWhitespace })
        return parts.count == 2 && parts[0] == key ? String(parts[1]) : nil
      }.first
    }
    guard value("interface:") == device, let ip = value("gateway:"),
      IPv4.valid(ip)
    else { return nil }
    return ip
  }
  func homeRoute() -> (String, String)? {
    guard let device = wifi?.interfaceName, let address = gateway(device) else { return nil }
    return (device, address)
  }
  private func ping(_ ip: String, from device: String) -> Double? {
    Parsing.ping(
      Command.text(
        "/sbin/ping", ["-n", "-q", "-b", device, "-c", "1", "-W", "1200", "-t", "2", ip]))
  }
  func current() -> String? {
    guard let ssid = wifi?.ssid(), !ssid.isEmpty, ssid != "<redacted>" else { return nil }
    return ssid
  }
  // Read only. A configured IPv4 address is distinct from the default route.
  private func ethernetConnected() -> Bool? {
    guard let store = SCDynamicStoreCreate(nil, "wiup" as CFString, nil, nil),
      let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface]
    else { return nil }
    for interface in interfaces {
      guard
        SCNetworkInterfaceGetInterfaceType(interface) as String? == kSCNetworkInterfaceTypeEthernet
          as String,
        let device = SCNetworkInterfaceGetBSDName(interface) as String?
      else { continue }
      if let state = SCDynamicStoreCopyValue(
        store, "State:/Network/Interface/\(device)/IPv4" as CFString) as? [String: Any],
        let addresses = state["Addresses"] as? [String],
        addresses.contains(where: { !$0.hasPrefix("169.254.") })
      {
        return true
      }
    }
    return false
  }
  // A ping filter alone should never summon the user. No HTTP request or payload.
  private func tcpReachable() -> Bool {
    let options = NWParameters.tcp
    options.requiredInterfaceType = .wifi
    let connection = NWConnection(host: "1.1.1.1", port: 443, using: options)
    let ready = DispatchSemaphore(value: 0)
    connection.stateUpdateHandler = { state in
      if case .ready = state { ready.signal() }
    }
    connection.start(queue: .global(qos: .utility))
    defer { connection.cancel() }
    return ready.wait(timeout: .now() + 2) == .success
  }
  func measure(confirmOutage: Bool = false) -> Snapshot {
    let adapter = wifi
    let name = current()
    let accessPoint = adapter?.bssid()?.lowercased()
    let initialSecurity = adapter?.security()
    let value = adapter?.rssiValue() ?? 0
    let dbm: Int? = (-120 ... -1).contains(value) ? value : nil
    let channel = adapter?.wlanChannel()
    let band: String
    switch channel?.channelBand {
    case .band2GHz: band = "2.4 GHz"
    case .band5GHz: band = "5 GHz"
    case .band6GHz: band = "6 GHz"
    default: band = "Wi-Fi"
    }
    let device = adapter?.interfaceName ?? ""
    let router = gateway(device)
    var local: Double?
    var remote: Double?
    if let router {
      local = ping(router, from: device)
      remote = ping("1.1.1.1", from: device) ?? ping("8.8.8.8", from: device)
    }
    let reached = confirmOutage && router != nil && remote == nil && tcpReachable()
    let probing = confirmOutage && router != nil
    let before = probing ? HomeClient.macCount(device) : nil
    let start = ProcessInfo.processInfo.systemUptime
    let quality =
      probing
      ? QualityProbe.measure(device: device, tcpReached: reached) : nil
    let after = probing ? HomeClient.macCount(device) : nil
    let burst = BurstLoad(
      before: before, after: after, seconds: ProcessInfo.processInfo.systemUptime - start)
    // Discard a measurement spanning two associations. Neither identity nor
    // negotiated mode can be borrowed from the other end of the probe.
    if current() != name || accessPoint != adapter?.bssid()?.lowercased()
      || initialSecurity != adapter?.security() || (quality != nil && gateway(device) != router)
    {
      return Snapshot(
        link: Link(nil, Sample(dbm: nil, local: nil, remote: nil, active: false)), band: "Wi-Fi",
        channel: 0)
    }
    let security: WiFiSecurity? =
      dbm == nil && name == nil ? nil : initialSecurity.map(Self.mode) ?? .unknown
    let sample = Sample(
      dbm: dbm, local: local, remote: remote, active: router != nil, quality: quality)
    return Snapshot(
      link: Link(name, sample), band: band, channel: channel?.channelNumber ?? 0,
      wired: ethernetConnected(), tcpReached: reached,
      accessPoint: accessPoint,
      personal: security?.personal == true, security: security,
      macBytes: after, burst: burst)
  }

  func currentKey() -> ReconnectGrant? {
    ReconnectGrant(name: current(), accessPoint: wifi?.bssid())
  }

  func speed(expected: ReconnectGrant?) -> Speed? {
    guard let device = wifi?.interfaceName, let router = gateway(device), currentKey() == expected
    else { return nil }
    let data = Command.read("/usr/bin/networkQuality", ["-I", device, "-M", "12", "-c"], limit: 22)
    guard wifi?.interfaceName == device, gateway(device) == router, currentKey() == expected else {
      return nil
    }
    return Parsing.speed(data, interface: device)
  }
  func currentSecurity() -> WiFiSecurity? { wifi.map { Self.mode($0.security()) } }
  static func mode(_ security: CWSecurity) -> WiFiSecurity {
    switch security {
    case .none: return .open
    case .WEP, .dynamicWEP, .wpaPersonal, .wpaPersonalMixed, .wpaEnterprise, .wpaEnterpriseMixed:
      return .legacy
    case .wpa2Personal: return .wpa2
    case .wpa3Personal: return .wpa3
    case .wpa3Transition: return .transition
    case .wpa2Enterprise, .wpa3Enterprise: return .enterprise
    case .OWE, .oweTransition: return .enhancedOpen
    default: return .unknown
    }
  }
  private func protected(_ network: CWNetwork, in book: PlaceBook) -> Bool {
    guard !network.supportsSecurity(.none), !network.supportsSecurity(.WEP),
      !network.supportsSecurity(.wpaPersonal), !network.supportsSecurity(.wpaPersonalMixed),
      let key = ReconnectGrant(name: network.ssid, accessPoint: network.bssid)
    else { return false }
    let mode: WiFiSecurity
    if network.supportsSecurity(.wpa3Transition)
      || (network.supportsSecurity(.wpa2Personal) && network.supportsSecurity(.wpa3Personal))
    {
      mode = .transition
    } else if network.supportsSecurity(.wpa3Personal) {
      mode = .wpa3
    } else if network.supportsSecurity(.wpa2Personal) {
      mode = .wpa2
    } else {
      return false
    }
    return SecurityCheck(mode: mode, key: key, book: book).permitsChange
  }
  func permitsCurrent(_ key: ReconnectGrant?, in book: PlaceBook) -> Bool {
    guard let key, let device = wifi, currentKey() == key else { return false }
    return SecurityCheck(mode: Self.mode(device.security()), key: key, book: book).permitsChange
  }
  private func savedNetworks(_ id: String) -> Set<String> {
    let output = Command.text("/usr/sbin/networksetup", ["-listpreferredwirelessnetworks", id])
    return Set(
      output.split(separator: "\n").dropFirst().map { line in
        String(line.drop(while: { $0 == "\t" }))
      }.filter { !$0.isEmpty && $0 != "<redacted>" })
  }

  func savedChoices() -> [String] {
    guard let id = wifi?.interfaceName else { return [] }
    return savedNetworks(id).filter(Rules.validName).sorted {
      $0.localizedStandardCompare($1) == .orderedAscending
    }
  }

  func compare(_ places: PlaceBook = PlaceBook()) -> ComparisonState {
    guard let device = wifi, let id = device.interfaceName, gateway(id) != nil else {
      return .failed("이 Mac이 Wi-Fi로 인터넷에 연결돼 있는지 확인해 주세요.")
    }
    guard let source = current() else { return .access }
    let initialKey = currentKey()
    let saved = savedNetworks(id)
    guard !saved.isEmpty else {
      return .failed("저장된 Wi-Fi 목록을 읽을 수 없어요. Mac의 Wi-Fi 설정에서 저장된 네트워크를 확인해 주세요.")
    }
    let networks: Set<CWNetwork>
    do { networks = try device.scanForNetworks(withName: nil) } catch {
      return .failed("주변 Wi-Fi를 확인하지 못했어요. 잠시 뒤 다시 시도해 주세요.")
    }
    let signal = device.rssiValue()
    guard source == current(), initialKey == currentKey(), gateway(id) != nil,
      (-120 ... -1).contains(signal)
    else {
      return .failed("연결이 바뀌었거나 현재 신호를 읽지 못했어요. 다시 비교해 주세요.")
    }
    let visible = networks.compactMap { network -> RadioReading? in
      guard let ssid = network.ssid, saved.contains(ssid) else { return nil }
      return RadioReading(ssid, network.rssiValue, protected: protected(network, in: places))
    }
    var history: [String: Place.Stats] = [:]
    var keys: [String: ReconnectGrant] = [:]
    let now = Date()
    for (name, group) in Dictionary(grouping: networks, by: { $0.ssid }) {
      guard let name, group.count == 1, let radio = group.first,
        let key = ReconnectGrant(name: name, accessPoint: radio.bssid), let item = places[key]
      else { continue }
      history[name] = item.stats(now)
      keys[name] = key
    }
    let secure = permitsCurrent(initialKey, in: places)
    return .result(
      SignalComparison(
        current: RadioReading(source, signal, protected: secure), saved: saved, readings: visible,
        time: now, history: history, sourceKey: initialKey, historyKeys: keys))
  }

  func ready(_ rules: Rules) -> Bool {
    guard let device = wifi, let id = device.interfaceName, gateway(id) != nil else { return false }
    if let pair = qualityPair {
      guard rules.mode == .automatic, rules.source == pair.source.name,
        rules.target == pair.target.name,
        currentKey() == pair.source, AudioActivity.idle(), ethernetConnected() == false,
        let before = HomeClient.macCount(id)
      else { return false }
      let live = measure(confirmOutage: true)
      guard live.key == pair.source, live.personal, live.wired == false,
        QualityPair.wirelessDelay(live.link.sample),
        ReconnectPolicy.quiet(before: before, after: HomeClient.macCount(id)), AudioActivity.idle()
      else { return false }
    }
    let known = savedNetworks(id)
    guard let expectedSource, expectedSource.name == rules.source,
      permitsCurrent(expectedSource, in: profiles),
      known.contains(rules.source), known.contains(rules.target),
      let matches = try? device.scanForNetworks(withName: rules.target),
      !matches.isEmpty,
      matches.allSatisfy({ $0.ssid == rules.target && protected($0, in: profiles) }),
      matches.contains(where: { (-70 ... -1).contains($0.rssiValue) })
    else { return false }
    if let pair = qualityPair {
      guard currentKey() == pair.source, let best = matches.map({ $0.rssiValue }).max(),
        pair.matches(
          targetRadios: matches.map { $0.bssid }, signal: device.rssiValue(), other: best)
      else { return false }
    }
    if let backup {
      guard backup.rules == rules, stillAssociated(backup.source),
        matches.allSatisfy({ $0.bssid?.lowercased() == backup.target.id }),
        let before = HomeClient.macCount(id)
      else { return false }
      let fresh = measure(confirmOutage: true)
      guard fresh.key == backup.source, BackupPlan.outage(fresh.link.sample),
        !checkPortals || PortalProbe.check() == .unknown,
        ReconnectPolicy.quiet(before: before, after: HomeClient.macCount(id)),
        stillAssociated(backup.source)
      else { return false }
    }
    if let selection,
      !selection.matchesSelection(
        source: currentKey(), target: rules.target, radios: matches.map { $0.bssid })
    {
      return false
    }
    if let gain = minimumGain {
      let currentSignal = device.rssiValue()
      return (-120 ... -1).contains(currentSignal)
        && matches.contains {
          (-70 ... -1).contains($0.rssiValue) && $0.rssiValue - currentSignal >= gain
        }
    }
    return true
  }
  func activity() -> ActivityHold? {
    guard protectsActivity else { return nil }
    guard let id = wifi?.interfaceName, let before = HomeClient.macCount(id) else {
      return .unknown
    }
    Thread.sleep(forTimeInterval: 1)
    return ActivityHold.check(
      online: sourceOnline, audio: AudioActivity.active(), before: before,
      after: HomeClient.macCount(id))
  }
  func lateActivity() -> ActivityHold? {
    guard protectsActivity, sourceOnline else { return nil }
    switch AudioActivity.active() {
    case true?: return .audio
    case nil: return .unknown
    case false?: return nil
    }
  }
  func join(_ name: String, proceed: () -> Bool) -> Bool {
    guard let device = wifi, let id = device.interfaceName, let expectedSource,
      let fromKey = currentKey(), name == expectedSource.name || fromKey == expectedSource,
      permitsCurrent(fromKey, in: profiles)
    else { return false }
    if qualityPair == nil && backup == nil {
      guard let radios = try? device.scanForNetworks(withName: name), !radios.isEmpty,
        radios.allSatisfy({ $0.ssid == name && protected($0, in: profiles) }),
        name != expectedSource.name
          || radios.allSatisfy({ $0.bssid?.lowercased() == expectedSource.id }),
        selection == nil || name == expectedSource.name
          || selection?.matchesSelection(
            source: fromKey, target: name, radios: radios.map { $0.bssid }) == true
      else { return false }
    }
    if let selection, name == selection.suggestion?.name, let source = selection.sourceKey,
      currentKey() != source
    {
      return false
    }
    if let pair = qualityPair {
      let forward = name == pair.target.name
      let from = forward ? pair.source : pair.target
      let to = forward ? pair.target : pair.source
      guard name == to.name, let device = wifi, currentKey() == from,
        let radios = try? device.scanForNetworks(withName: name), !radios.isEmpty,
        radios.allSatisfy({
          $0.ssid == name && protected($0, in: profiles) && $0.bssid?.lowercased() == to.id
        })
      else { return false }
      if forward {
        guard let best = radios.map({ $0.rssiValue }).max(), let before = HomeClient.macCount(id),
          AudioActivity.idle()
        else { return false }
        Thread.sleep(forTimeInterval: 1)
        guard trusted(device),
          pair.matches(
            targetRadios: radios.map { $0.bssid }, signal: device.rssiValue(), other: best),
          gateway(id) != nil, ethernetConnected() == false, AudioActivity.idle(),
          ReconnectPolicy.quiet(before: before, after: HomeClient.macCount(id))
        else { return false }
      }
      guard currentKey() == from else { return false }
    }
    if let backup {
      let forward = name == backup.target.name
      let from = forward ? backup.source : backup.target
      let to = forward ? backup.target : backup.source
      guard name == to.name, current() == from.name, wifi?.bssid()?.lowercased() == from.id,
        let radios = try? wifi?.scanForNetworks(withName: name), !radios.isEmpty,
        radios.allSatisfy({
          $0.ssid == name && protected($0, in: profiles) && $0.bssid?.lowercased() == to.id
        }),
        !forward || radios.contains(where: { (-70 ... -1).contains($0.rssiValue) }),
        current() == from.name, wifi?.bssid()?.lowercased() == from.id,
        !forward || stillAssociated(from)
      else { return false }
    }
    guard permitsCurrent(fromKey, in: profiles), proceed() else { return false }
    _ = Command.read("/usr/sbin/networksetup", ["-setairportnetwork", id, name], limit: 18)
    return true
  }
  func verify() -> Link {
    Thread.sleep(forTimeInterval: 3)
    let result = measure()
    guard let mode = result.security,
      SecurityCheck(mode: mode, key: result.key, book: profiles).permitsChange,
      result.link.name != expectedSource?.name || result.key == expectedSource
    else {
      return Link(nil, Sample(dbm: nil, local: nil, remote: nil, active: false))
    }
    if let pair = qualityPair {
      let expected = result.link.name == pair.target.name ? pair.target : pair.source
      guard result.key == expected, result.personal else {
        if let name = result.link.name, name != pair.source.name && name != pair.target.name {
          return result.link
        }
        return Link(nil, Sample(dbm: nil, local: nil, remote: nil, active: false))
      }
    }
    if let backup, let name = result.link.name {
      let expected = name == backup.target.name ? backup.target : backup.source
      if result.key != expected || !result.personal {
        return Link(nil, Sample(dbm: nil, local: nil, remote: nil, active: false))
      }
    }
    return result.link
  }
}

enum IPv4 {
  static func valid(_ string: String) -> Bool {
    let bytes = string.split(separator: ".", omittingEmptySubsequences: false)
    return bytes.count == 4 && bytes.allSatisfy { UInt8($0) != nil }
  }
}

extension MacAdapter: ReconnectAdapter {
  private func trusted(_ device: CWInterface) -> Bool {
    Self.mode(device.security()).personal
  }
  func grantForCurrent() -> ReconnectGrant? {
    guard let device = wifi, trusted(device), let (id, _) = homeRoute(),
      let grant = ReconnectGrant(name: current(), accessPoint: device.bssid()),
      savedNetworks(id).contains(grant.name), stillAssociated(grant)
    else { return nil }
    return grant
  }
  func stillAssociated(_ grant: ReconnectGrant) -> Bool {
    guard let device = wifi, permitsCurrent(grant, in: profiles),
      (-70 ... -1).contains(device.rssiValue()),
      homeRoute() != nil, ethernetConnected() == false
    else { return false }
    return ReconnectGrant(name: current(), accessPoint: device.bssid()) == grant
  }

  func readyToReconnect(_ grant: ReconnectGrant) -> Bool {
    guard stillAssociated(grant), let device = wifi, let id = device.interfaceName,
      savedNetworks(id).contains(grant.name),
      let matches = try? device.scanForNetworks(withName: grant.name),
      matches.allSatisfy({
        $0.ssid == grant.name && $0.bssid?.lowercased() == grant.id && protected($0, in: profiles)
      }),
      matches.contains(where: {
        $0.bssid?.lowercased() == grant.id && (-70 ... -1).contains($0.rssiValue)
      }),
      let before = HomeClient.macCount(id)
    else { return false }
    let result = measure(confirmOutage: true)
    guard ReconnectPolicy.quiet(before: before, after: HomeClient.macCount(id))
    else { return false }
    return result.accessPoint == grant.id && result.link.name == grant.name
      && ReconnectPolicy.localOutage(result.link.sample)
  }

  func rejoin(_ grant: ReconnectGrant, started: () -> Void) -> Bool {
    guard let device = wifi, let id = device.interfaceName, stillAssociated(grant),
      let before = HomeClient.macCount(id),
      let matches = try? device.scanForNetworks(withName: grant.name), !matches.isEmpty,
      matches.allSatisfy({
        $0.ssid == grant.name && $0.bssid?.lowercased() == grant.id && protected($0, in: profiles)
      }),
      ReconnectPolicy.quiet(before: before, after: HomeClient.macCount(id)), stillAssociated(grant)
    else { return false }
    started()
    device.disassociate()
    Thread.sleep(forTimeInterval: 0.6)
    // If macOS or the user already chose a network, don't override it.
    if current() == nil && device.bssid() == nil && device.powerOn() {
      _ = Command.read("/usr/sbin/networksetup", ["-setairportnetwork", id, grant.name], limit: 18)
    }
    return true
  }
  func verifyRejoin() -> Link { verify() }

  func channelSurvey() -> ChannelSurvey? {
    guard let device = wifi, let here = device.wlanChannel(),
      let bssid = device.bssid()?.lowercased(), !bssid.isEmpty,
      let supported = device.supportedWLANChannels(),
      let networks = try? device.scanForNetworks(withName: nil),
      device.bssid()?.lowercased() == bssid,
      device.wlanChannel()?.channelNumber == here.channelNumber,
      networks.contains(where: { $0.bssid?.lowercased() == bssid })
    else { return nil }
    let band: ChannelSurvey.Band
    switch here.channelBand {
    case .band2GHz: band = .low
    case .band5GHz: band = .high
    default: return nil
    }
    let channels = Set(supported.filter { $0.channelBand == here.channelBand }.map(\.channelNumber))
    let others = networks.compactMap { item -> ChannelSurvey.Radio? in
      guard let address = item.bssid?.lowercased(), address != bssid,
        let channel = item.wlanChannel, channel.channelBand == here.channelBand
      else { return nil }
      return ChannelSurvey.Radio(channel.channelNumber, item.rssiValue)
    }
    return ChannelSurvey(
      band: band, channel: here.channelNumber, supported: channels, others: others)
  }
}
