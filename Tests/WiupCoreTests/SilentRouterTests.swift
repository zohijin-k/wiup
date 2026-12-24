import Foundation
import Testing

@testable import WiupCore

/// Managed networks often drop pings to the gateway while the internet works.
struct SilentRouterTests {
  let now = Date(timeIntervalSince1970: 9000)
  let key = ReconnectGrant(name: "Campus", accessPoint: "02:34:56:78:90:20")!

  func monitor(_ rows: [(local: Double?, remote: Double?)], dbm: Int? = -60) -> Monitor {
    Monitor(
      rows.enumerated().map { i, row in
        Sample(
          time: now.addingTimeInterval(Double(i - rows.count + 1) * 30), dbm: dbm,
          local: row.local, remote: row.remote)
      }, now: now)
  }
  func resolve(_ m: Monitor) -> Indicator { Indicator.resolve(m, paused: false, repairing: false) }

  @Test func workingInternetTurnsNormalAfterThreeChecks() {
    let early = monitor([(nil, 10), (nil, 10)])
    #expect(early.advice == .missingRouter && resolve(early) == .inactive)
    let silent = monitor([(nil, 10), (nil, 10), (nil, 10)])
    #expect(silent.routerSilent && silent.advice == .stable && resolve(silent) == .normal)
    #expect(silent.lamp(.router) == .unknown)
    #expect(silent.nextStep.contains("공유기"))
    let status = QuickStatus(silent)
    #expect(status.title == "연결 정상" && status.action == nil && status.indicator == .normal)
  }
  @Test func routerThatAnsweredRecentlyIsNotSilent() {
    let m = monitor([(nil, 10), (4, 10), (nil, 10)])
    #expect(!m.routerSilent && m.advice == .missingRouter && resolve(m) == .inactive)
    #expect(!monitor([(nil, 10), (nil, 10), (4, 10)]).routerSilent)
  }
  @Test func realProblemsStillShow() {
    let outage = monitor([(nil, nil), (nil, nil), (nil, nil)])
    #expect(!outage.routerSilent && outage.advice == .offline && resolve(outage) == .inactive)
    let dropped = monitor([(nil, 10), (nil, 10), (nil, nil)])
    #expect(dropped.advice == .offline)
    #expect(
      Indicator.resolve(dropped, paused: false, repairing: false, remedy: .reconnect) == .degraded)
    #expect(monitor([(nil, 200), (nil, 200), (nil, 200)]).alert == .internetSlow)
    #expect(monitor([(nil, 200), (nil, 200), (nil, 10)]).advice == .unstable)
    let unsignalled = monitor([(nil, 10), (nil, 10), (nil, 10)], dbm: nil)
    #expect(unsignalled.advice == .missingSignal && resolve(unsignalled) == .inactive)
  }
  @Test func rejoiningAKnownNetworkNeedsNoNewWait() {
    var known = SilentRouters()
    known.observe("Campus", monitor([(nil, 10), (nil, 10)]))
    #expect(!known.contains("Campus"))
    known.observe("Campus", monitor([(nil, 10), (nil, 10), (nil, 10)]))
    known.observe(nil, monitor([(nil, 10), (nil, 10), (nil, 10)]))
    #expect(known.contains("Campus") && !known.contains("Home") && !known.contains(nil))

    let first = Sample(time: now, dbm: -60, local: nil, remote: 10)
    let rejoined = Monitor([first], now: now, silentRouter: known.contains("Campus"))
    #expect(rejoined.advice == .stable && resolve(rejoined) == .normal)
    let elsewhere = Monitor([first], now: now, silentRouter: known.contains("Home"))
    #expect(elsewhere.advice == .missingRouter && resolve(elsewhere) == .inactive)

    known.observe("Campus", monitor([]))
    #expect(known.contains("Campus"))
  }
  @Test func onlyRepeatedAnswersEndTheSilence() {
    var known = SilentRouters()
    known.observe("Campus", monitor([(nil, 10), (nil, 10), (nil, 10)]))
    known.observe("Campus", monitor([(4, 10)]))
    known.observe("Campus", monitor([(4, 10), (4, 10)]))
    #expect(known.contains("Campus"))
    // Silence in between starts the count again.
    known.observe("Campus", monitor([(4, 10), (4, 10), (nil, 10)]))
    known.observe("Campus", monitor([(4, 10)]))
    known.observe("Campus", monitor([(4, 10), (4, 10)]))
    #expect(known.contains("Campus"))
    known.observe("Campus", monitor([(4, 10), (4, 10), (4, 10)]))
    #expect(!known.contains("Campus"))
    // An answering gateway is never learned as silent.
    known.observe("Home", monitor([(4, 10)]))
    #expect(!known.contains("Home"))
  }
  /// Recorded while walking between buildings on one managed network.
  @Test func oneAnswerWhileMovingKeepsTheNextPlaceNormal() {
    var known = SilentRouters()
    known.observe("Campus", monitor([(nil, 10), (nil, 10), (nil, 10)]))
    known.observe("Campus", monitor([(281, 14)], dbm: -78))
    known.observe("Campus", monitor([]))
    let arrival = Sample(time: now, dbm: -73, local: nil, remote: 9)
    let arrived = Monitor([arrival], now: now, silentRouter: known.contains("Campus"))
    #expect(arrived.advice == .weakButResponsive && resolve(arrived) == .normal)
  }
  @Test func manualCheckUsesWhatIsKnown() {
    let manual = Sample(time: now, dbm: -60, local: nil, remote: 10)
    let silent = monitor([(nil, 10), (nil, 10), (nil, 10)])
    #expect(QuickStatus(silent, manual: manual).indicator == .normal)
    #expect(QuickStatus(monitor([(4, 10)]), manual: manual).indicator == .inactive)
  }
  @Test func transferDelayIsFoundOnlyWhenSilenceIsKnown() {
    func run(silent: Bool) -> Experience.Finding? {
      var e = Experience()
      for n in 0..<7 {
        let ms = n < 5 ? 10 : 60
        let lines = (0..<5).map { "icmp_seq=\($0) time=\(ms) ms" }.joined(separator: "\n")
        let echoes = EchoSeries(
          lines + "\n5 packets transmitted, 5 packets received, 0.0% packet loss")!
        e.observe(
          Sample(
            time: now.addingTimeInterval(Double(n) * 30), dbm: -60, local: nil, remote: 10,
            quality: Quality(echoes: echoes, lookupMS: 4)),
          key: key,
          load: BurstLoad(
            before: ByteCount(0, 0), after: ByteCount(0, n < 5 ? 0 : 300_000), seconds: 1),
          eligible: true, routerSilent: silent)
      }
      return e.finding
    }
    #expect(run(silent: true) == .upload)
    #expect(run(silent: false) == nil)
  }
  @Test func silenceNeverPermitsReconnect() {
    let grant = ReconnectGrant(name: "Campus", accessPoint: "02:34:56:78:90:20")!
    var policy = ReconnectPolicy()
    for n in 0..<8 {
      let s = Sample(
        time: now.addingTimeInterval(Double(n) * 30), dbm: -60, local: nil, remote: 10)
      let allowed = policy.eligible(
        Link("Campus", s), accessPoint: "02:34:56:78:90:20", grant: grant, blocked: false,
        routerResponded: false, lastAction: nil)
      #expect(!allowed)
    }
  }
}
