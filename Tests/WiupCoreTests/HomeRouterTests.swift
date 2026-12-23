import Foundation
import Testing

@testable import WiupCore

@Test func onlyPrivateGatewayDescriptionIsAccepted() {
  for value in ["192.168.0.1", "10.16.2.3", "172.16.5.5", "172.31.255.1"] {
    #expect(HomeRouter.isPrivate(value))
  }
  for value in [
    "172.32.0.1", "172.15.0.1", "0.0.0.0", "127.0.0.1", "10...2.3.4", "10.1.2.300", "10.1.2.03",
    "example.com", "192.168.0.1/",
  ] {
    #expect(!HomeRouter.isPrivate(value))
  }
  let gateway = "192.168.0.1"
  func port(_ value: String) -> UInt16? {
    HomeRouter.port(in: "HTTP/1.1 200 OK\r\nLOCATION: \(value)\r\n\r\n", gateway: gateway)
  }
  #expect(port("http://192.168.0.1:62735/rootDesc.xml") == 62735)
  for value in [
    "http://192.168.0.2:62735/rootDesc.xml", "http://192.168.0.1:99999/rootDesc.xml",
    "http://192.168.0.1:80/rootDesc.xml", "http://192.168.0.1:62735/other",
    "http://192.168.0.1:62735@other:5555/rootDesc.xml",
    "http://192.168.0.1:62735/rootDesc.xml\r\nlocation: http://host",
  ] {
    #expect(port(value) == nil)
  }
}

@Test func homeUsesSavedPairOnlyWhenLinkedFromThatPair() throws {
  var rules = Rules()
  rules.source = "Home"
  rules.target = "Home 5G"
  let gateway = "192.168.0.1"
  let home = HomeRouter(
    gateway: gateway, identifier: "uuid:router-1", model: "ipTIME AX2004T", current: "Home",
    rules: rules)
  #expect(home.matches("Home 5G", gateway: gateway))
  #expect(!home.matches("Home", gateway: "192.168.1.1"))
  #expect(!home.matches("Cafe", gateway: gateway))
  #expect(!home.matches(nil, gateway: gateway))
  let encoded = try JSONEncoder().encode(home)
  #expect(try JSONDecoder().decode(HomeRouter.self, from: encoded) == home)
  let single = HomeRouter(
    gateway: gateway, identifier: "uuid:other", model: "ipTIME", current: "Other", rules: rules)
  #expect(single.networks == ["Other"])
}

@Test func homeTrafficNeverTurnsResetsOrGapsIntoSpikes() {
  func reading(_ time: Double, _ uptime: UInt64, _ count: UInt64, _ state: Bool = true)
    -> HomeReading
  {
    HomeReading(
      time: Date(timeIntervalSince1970: time), connected: state, uptime: uptime,
      total: ByteCount(count, count / 2), mac: ByteCount(count / 4, count / 8))
  }
  let first = reading(0, 400, 1_000_000)
  let next = reading(30, 430, 31_000_000)
  let traffic = HomeTraffic(next, previous: first)
  #expect(traffic.internet?.down == 8)
  #expect(traffic.internet?.up == 4)
  #expect(traffic.mac?.down == 2)
  #expect(traffic.mac?.up == 1)
  #expect(HomeTraffic(first, previous: nil).internet == nil)
  for end in [
    reading(30, 1, 31_000_000), reading(30, 430, 5000), reading(100, 500, 31_000_000),
    reading(0, 400, 1_200_000), reading(30, 430, 31_000_000, false),
  ] {
    #expect(HomeTraffic(end, previous: first).internet == nil)
  }
}

@Test func wanContextOnlyChangesAdviceAfterConfirmedFailure() {
  var help = Assistance()
  for i in 0...3 {
    let sample = Sample(
      time: Date(timeIntervalSince1970: Double(i * 30)), dbm: -60, local: 4,
      remote: i == 3 ? 12 : nil)
    help.observe(sample, wanDisconnected: true)
    if i == 2 {
      #expect(help.remedy == .wan)
      #expect(help.remedy?.destination == .router)
    } else {
      #expect(help.remedy == nil)
    }
  }
}

@Test func onlySustainedInternetDelayAndUsageTogetherProduceAHint() {
  var trend = HomeTrend()
  func feed(_ time: Double, _ remote: Double, _ local: Double = 3, up: UInt64 = 0, down: UInt64 = 0)
  {
    trend.observe(
      Sample(time: Date(timeIntervalSince1970: time), dbm: -50, local: local, remote: remote),
      usage: Usage(previous: ByteCount(0, 0), current: ByteCount(down, up), seconds: 30))
  }
  for t in [0.0, 30, 60, 90, 120] { feed(t, 11) }
  feed(150, 165, up: 15_000_000)
  #expect(trend.hint == nil)
  feed(180, 170, up: 15_000_000)
  #expect(trend.hint == .upload)
  feed(210, 167, 100, up: 15_000_000)
  #expect(trend.hint == nil)
  feed(240, 176, down: 50_000_000)
  feed(270, 184, down: 50_000_000)
  #expect(trend.hint == .download)
  feed(300, 17, down: 50_000_000)
  #expect(trend.hint == nil)
  feed(460, 188, down: 50_000_000)
  feed(490, 189, down: 50_000_000)
  #expect(trend.hint == nil)
}
