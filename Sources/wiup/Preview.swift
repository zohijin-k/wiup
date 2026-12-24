import AppKit
import SwiftUI
import WiupCore

@MainActor enum Preview {
  // Synthetic fixtures only. This command never starts the agent.
  static func render() {
    if CommandLine.arguments.contains("--quick") {
      drawQuickPanels()
      return
    }
    precondition(MacAdapter.mode(.none) == .open)
    precondition(MacAdapter.mode(.WEP) == .legacy && MacAdapter.mode(.wpaPersonalMixed) == .legacy)
    precondition(MacAdapter.mode(.wpa2Personal) == .wpa2 && MacAdapter.mode(.wpa3Personal) == .wpa3)
    precondition(MacAdapter.mode(.wpa3Transition) == .transition)
    precondition(MacAdapter.mode(.wpa3Enterprise) == .enterprise)
    precondition(MacAdapter.mode(.OWE) == .enhancedOpen)
    precondition(MacAdapter.mode(.unknown) == .unknown)
    let oldJournal = Data(
      #"{"samples":[],"events":[],"rules":{"mode":"관측","source":"","target":""},"incident":{"started":42}}"#
        .utf8)
    let migrated = try! JSONDecoder().decode(Journal.self, from: oldJournal)
    precondition(
      migrated.places == nil && migrated.reconnect == nil && migrated.assistance == nil
        && migrated.rules.mode == .monitor)
    var journal = Journal()
    let good = Quality(
      echoes: EchoSeries(
        "icmp_seq=0 time=11 ms\nicmp_seq=1 time=13 ms\nicmp_seq=2 time=10 ms\nicmp_seq=3 time=11 ms\nicmp_seq=4 time=13 ms\n5 packets transmitted, 5 packets received, 0.0% packet loss"
      ), lookupMS: 4.8)
    let lost = Quality(
      echoes: EchoSeries("5 packets transmitted, 0 packets received, 100.0% packet loss"),
      lookupMS: nil)
    let ms = [
      10, 10, 11, 10, 9, 9, 10, 10, 11, 10, 12, 24, 10, 15, 10, 10, 9, 11, 18, 12, 10, 10, 10, 10,
      19, 10, 17, 10, 10, 10,
    ]
    let dbm = [
      -73, -72, -73, -70, -70, -73, -72, -73, -72, -72, -71, -73, -70, -72, -73, -72, -73, -72, -74,
      -72, -73, -71, -73, -73, -73, -74, -72, -72, -73, -74,
    ]
    let local = [
      4, 5, 6, 3, 3, 4, 3, 4, 3, 4, 11, 11, 4, 3, 3, 5, 3, 4, 10, 4, 3, 5, 5, 5, 5, 4, 6, 3, 2, 5,
    ]
    for (i, v) in ms.enumerated() {
      journal.samples.append(
        Sample(
          time: Date().addingTimeInterval(Double(i - 29) * 30),
          dbm: dbm[i], local: Double(local[i]),
          remote: Double(v), quality: good))
    }
    journal.speed = Speed(down: 73.3, up: 64.1)
    journal.events = [LogEntry("우선 Wi-Fi 연결과 인터넷 응답을 확인했어요"), LogEntry("약한 Wi-Fi 신호")]
    var tracker = ImpactTracker()
    var rule = Rules()
    rule.source = "Home"
    rule.target = "Home 5G"
    rule.mode = .automatic
    func observed(_ offset: Double, _ name: String, _ ok: Bool) -> Impact? {
      tracker.observe(
        Link(
          name,
          Sample(
            time: Date().addingTimeInterval(offset), dbm: -65, local: 5, remote: ok ? 11 : nil,
            quality: ok ? good : lost)))
    }
    for time in [-180.0, -150, -120] { _ = observed(time, "Home", false) }
    _ = tracker.switched(
      at: Date().addingTimeInterval(-114), rules: rule, outcome: .changed, manual: false)
    for time in [-99.0, -69] { _ = observed(time, "Home 5G", true) }
    let impact = observed(-39, "Home 5G", true)!
    precondition(impact.result == .recovered)
    journal.impacts = [impact]
    let model = Model(initial: journal)
    model.latest = Snapshot(
      link: Link(nil, journal.samples.last!), band: "5 GHz", channel: 149, wired: false)
    model.motion.update(model.indicator, animated: false)
    drawStrip()
    model.restoreDraft()
    let sizes = CommandLine.arguments.contains("--sizes")
    if sizes {
      let description = """
        <root xmlns="urn:schemas-upnp-org:device-1-0"><device><modelName>ipTIME AX2004T</modelName><UDN>uuid:sample-0001</UDN>
        <serviceList><service><serviceType>urn:schemas-upnp-org:service:WANIPConnection:1</serviceType><controlURL>/ctl/IPConn</controlURL></service>
        <service><serviceType>urn:schemas-upnp-org:service:WANCommonInterfaceConfig:1</serviceType><controlURL>/ctl/CmnIfCfg</controlURL></service></serviceList>
        </device></root>
        """
      precondition(
        HomeClient.description(HomeClient.xml(Data(description.utf8))!)?.model == "ipTIME AX2004T")
      let mismatch = description.replacingOccurrences(of: "/ctl/IPConn", with: "http://other/path")
      precondition(HomeClient.description(HomeClient.xml(Data(mismatch.utf8))!) == nil)
      precondition(HomeClient.xml(Data("<!DOCTYPE x><x/>".utf8)) == nil)
      checkTabMotion()
      checkWindow(model)
      checkNavigation(journal)
      checkRegistration(journal)
    }
    for index in 0...(sizes ? 83 : 7) {
      let page =
        index == 30
        ? 1
        : index >= 27
          ? 0
          : index >= 19
            ? [2, 1, 1, 0, 1, 0, 0, 1][index - 19]
            : index >= 16 ? 0 : index < 8 ? index % 3 : [0, 1, 2, 1][index % 4]
      let report = index == 7 || index == 11 || index == 15
      let size =
        index == 30
        ? CGSize(width: 640, height: 450)
        : index < 8 || index >= 16
          ? Panel.defaultSize
          : index < 12 ? CGSize(width: 640, height: 450) : CGSize(width: 1100, height: 775)
      if (16...18).contains(index) {
        let remote: [Double?] =
          index == 16
          ? [10, 11, 10, 10, 10] : index == 17 ? [180, 10, 200, 9, 164] : [11, 10, nil, nil, nil]
        model.log.samples = remote.enumerated().map { i, ms in
          Sample(
            time: model.clock.addingTimeInterval(Double(i - 4) * 30), dbm: -76, local: 3, remote: ms
          )
        }
        var help = Assistance()
        for sample in model.log.samples { help.observe(sample) }
        model.log.assistance = help
        model.motion.update(model.indicator, animated: false)
      } else {
        model.log.assistance = nil
      }
      if report {
        var history = WeeklyHistory()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: model.clock)
        for day in 0...6 {
          for hour in 8...22 where hour != 12 && (day + hour) % 9 != 0 {
            let t = calendar.date(byAdding: .hour, value: hour - 24 * (6 - day), to: today)!
            for i in 0..<30 {
              let instant = t.addingTimeInterval(Double(i * 30))
              guard instant <= model.clock else { continue }
              let delayed = hour == 19 && i < 6 && day % 2 == 0
              history.observe(
                Sample(
                  time: instant, dbm: i < 3 ? -74 : -65, local: delayed ? 91 : 5,
                  remote: delayed ? 175 : (day == 2 && hour == 9 && i == 0 ? nil : 10)))
            }
          }
        }
        model.log.weekly = history
      }
      model.comparison = nil
      let theme =
        index >= 3 && index != 32 && index != 36 && index != 40 && index != 42 && index != 46
          && index != 52 && index != 53 && index != 58 && index != 62 && index != 65 && index != 71
          && index != 76
        ? WindowTheme(stored: nil) : .light
      if page == 2 {
        model.log.priority = [.wired, .wifi, .hotspot]
        model.log.rules = Priority(model.log.priority).rules(
          mode: index == 2 ? .monitor : .preview, wifi: "Home 5G", hotspot: "Home")
        model.restoreDraft()
      }
      if index == 19 {
        model.log.samples = journal.samples
        model.motion.update(model.indicator, animated: false)
        model.wifiName = "Home Plus"
        model.configure { _ in throw CocoaError(.fileWriteOutOfSpace) }
      }
      if index >= 20 {
        model.restoreDraft()
        model.diskError = false
        model.log.samples = index == 23 || index == 26 ? journal.samples : []
        model.log.speed = nil
        model.paused = index == 22
        model.motion.update(model.indicator, animated: false)
      }
      if (24...25).contains(index) {
        let gain = index == 24 ? 18 : 8
        model.log.samples = journal.samples.map { sample in
          Sample(
            time: sample.time, dbm: sample.dbm.map { $0 + gain }, local: sample.local,
            remote: sample.remote)
        }
        model.latest = Snapshot(
          link: Link("Home 5G", model.log.samples.last!), band: "5 GHz", channel: 149)
        model.log.speed = journal.speed
        model.motion.update(model.indicator, animated: false)
        precondition(model.monitor.signalArcs == (index == 24 ? 3 : 2))
      }
      model.page = page
      let content: AnyView
      if index >= 82 {
        let demo = Self.retryDemo(quality: index == 83, good: good, lost: lost)
        content = AnyView(Panel(model: demo))
      } else if (70...78).contains(index) {
        let demo = Model(initial: Journal())
        let name = index == 71 ? "Coffee house · Guest 5 GHz" : "Studio"
        let key = ReconnectGrant(name: name, accessPoint: "02:34:56:78:90:11")!
        let mode: WiFiSecurity = [
          .wpa2, .open, .wpa2, .wpa3, .legacy, .enhancedOpen, .wpa3, .unknown, .wpa2,
        ][index - 70]
        var book = PlaceBook()
        if [70, 72, 73].contains(index) {
          book.save(Place(key: key, label: "작업실", personal: true))
          book.learnSecurity(index == 70 ? .wpa2 : .wpa3, key: key)
        }
        demo.log.places = book
        let time = demo.clock.addingTimeInterval(index == 77 ? -95 : 0)
        let sample = Sample(time: time, dbm: -56, local: 6, remote: 10, quality: good)
        demo.log.samples = [sample]
        demo.latest = Snapshot(
          link: Link(index == 76 ? nil : name, sample), band: "5 GHz", channel: 36, wired: false,
          accessPoint: index == 73 ? "02:34:56:78:90:12" : key.id, personal: mode.personal,
          security: mode, portal: index == 71 ? .intercepted : index == 75 ? .unknown : nil)
        let report = demo.securityReport(at: demo.clock)
        if index == 77 { precondition(report == nil) }
        if index == 72 {
          precondition(report?.check.warning == .securityChanged && report?.check.baseline == .wpa3)
        }
        if index == 73 {
          precondition(report?.check.differentRadio == true && report?.check.baseline == nil)
        }
        if index == 71 { precondition(report?.login == .suspected) }
        if index == 75 { precondition(report?.login == .inconclusive) }
        if index == 76 { precondition(report?.check.identified == false) }
        demo.showingSecurity = true
        content = AnyView(
          SecurityDetails(model: demo).environment(
            \.dynamicTypeSize, index == 78 ? .accessibility1 : .large))
      } else if (64...69).contains(index) {
        let demo = Model(initial: Journal())
        let key = ReconnectGrant(name: "Cafe Guest", accessPoint: "02:34:56:78:90:11")!
        let other = ReconnectGrant(name: key.name, accessPoint: "02:34:56:78:90:12")!
        let mode: WiFiSecurity = [.open, .legacy, .wpa2, .wpa2, .unknown, .wpa3][index - 64]
        var book = PlaceBook()
        if index == 66 || index == 67 {
          book.save(Place(key: key, label: "작업실", personal: true))
          book.learnSecurity(.wpa3, key: key)
        }
        demo.log.places = book
        let sample = Sample(time: demo.clock, dbm: -54, local: 3, remote: 10, quality: good)
        demo.log.samples = [sample]
        demo.latest = Snapshot(
          link: Link(key.name, sample), band: "5 GHz", channel: 44, wired: false,
          accessPoint: index == 67 ? other.id : key.id, personal: mode.personal, security: mode)
        demo.motion.update(demo.indicator, animated: false)
        let menu = QuickMenu(model: demo, theme: theme) { _ in }
        menu.menuNeedsUpdate(menu.menu)
        if index < 67 {
          precondition(demo.remedy?.isSecurity == true && demo.indicator == .degraded)
          precondition(menu.menu.items[0].title == demo.remedy?.title)
          precondition((menu.menu.items[0].view as? MenuSummary)?.button?.title == "Wi-Fi 설정 열기")
        } else {
          precondition(demo.protection?.permitsChange == (index == 69))
          precondition(
            menu.menu.items[0].title == demo.securityStatus
              || menu.menu.items[0].title.contains(demo.protection!.caption))
        }
        content =
          index == 68
          ? AnyView(
            SecurityDetails(model: demo).background(
              Color(nsColor: .windowBackgroundColor))) : AnyView(Panel(model: demo))
      } else if index >= 59 {
        let demo = Model(initial: Journal())
        let key = ReconnectGrant(name: "Studio 5G", accessPoint: "02:34:56:78:90:11")!
        let now = demo.clock
        var book = PlaceBook()
        book.save(Place(key: key, label: "공용 작업실에서 사용하는 긴 이름의 Wi-Fi", personal: true))
        demo.log.places = book
        for i in 0...4 {
          let sample = Sample(
            time: now.addingTimeInterval(Double(i - 4) * 30), dbm: -59 - i * 3,
            local: Double(i * 3 + 3), remote: 12, quality: good)
          demo.log.samples.append(sample)
          demo.watch.observe(sample, key: key, eligible: true, reference: nil)
          demo.latest = Snapshot(
            link: Link(key.name, sample), band: "5 GHz", channel: 44, wired: false,
            accessPoint: key.id, personal: true)
        }
        precondition(demo.earlySignal?.kind == .signal)
        let menu = QuickMenu(model: demo, theme: theme) { _ in }
        menu.menuNeedsUpdate(menu.menu)
        precondition(menu.menu.items[0].title == demo.earlySignal?.kind.title)
        demo.motion.update(demo.indicator, animated: false)
        func receipt(_ seconds: Double, _ result: Impact.FollowUp) -> Impact {
          let time = now.addingTimeInterval(-seconds)
          var tracker = ImpactTracker()
          for i in -3 ... -1 {
            _ = tracker.observe(
              Link(
                key.name,
                Sample(
                  time: time.addingTimeInterval(Double(i) * 30), dbm: -56, local: 4, remote: nil,
                  quality: lost)))
          }
          var item = tracker.reconnected(at: time, grant: key, outcome: .changed)!
          for i in 0..<3 {
            item = tracker.observe(
              Link(
                key.name,
                Sample(
                  time: time.addingTimeInterval(Double(i) * 30), dbm: -58, local: 4, remote: 12,
                  quality: good)))!
          }
          item.record(
            result, finding: index >= 79 ? [Impact.Finding.router, .loss, .mixed][index - 79] : nil)
          return item
        }
        demo.log.impacts = [
          receipt(540, .sustained), receipt(1800, .interrupted), receipt(3600, .noGain),
        ]
        if index >= 61 {
          demo.showEvents()
          precondition(
            demo.page == 1 && demo.records.section == .events && demo.records.eventAnchor == nil)
        }
        if index >= 79 { demo.log.impacts = [receipt(540, .noGain)] }
        if index == 63 {
          demo.log.impacts = [receipt(120, .pending)]
          var holds = HoldHistory()
          for (hours, reason) in [(50.0, ActivityHold.audio), (26, .transfer), (3, .audio)] {
            holds.record(reason, at: demo.clock.addingTimeInterval(-hours * 3600))
          }
          demo.log.holds = holds
          precondition(holds.count(.audio, now: demo.clock) == 2)
        }
        content = AnyView(
          Panel(model: demo).environment(\.dynamicTypeSize, index == 60 ? .accessibility1 : .large))
      } else if index >= 55 {
        let demo = Model(initial: Journal())
        let key = ReconnectGrant(name: "Studio 5G", accessPoint: "02:34:56:78:90:11")!
        var book = PlaceBook()
        book.save(Place(key: key, label: "작업실", personal: true))
        let now = demo.clock
        for i in 1...4 {
          let test = Speed(
            time: now.addingTimeInterval(Double(i - 4) * 600), down: 73, up: i == 4 ? 5 : 28,
            rpm: 400, idleHTTP: 16, loadedHTTP: 150)
          book.recordTest(test, key: key)
        }
        demo.log.places = book
        let gaps = index == 56 || index == 58
        let output =
          gaps
          ? "icmp_seq=0 time=10 ms\nicmp_seq=3 time=12 ms\nicmp_seq=4 time=11 ms\n5 packets transmitted, 3 packets received, 40.0% packet loss"
          : (0..<5).map { "icmp_seq=\($0) time=100 ms" }.joined(separator: "\n")
            + "\n5 packets transmitted, 5 packets received, 0.0% packet loss"
        for i in 0...7 {
          let q = i < 6 ? good : Quality(echoes: EchoSeries(output), lookupMS: 3)
          let sample = Sample(
            time: now.addingTimeInterval(Double(i - 7) * 30), dbm: -54, local: 3, remote: 10,
            quality: q)
          demo.log.samples.append(sample)
          let load = BurstLoad(
            before: ByteCount(0, 0), after: ByteCount(0, i < 6 ? 500 : 500000), seconds: 1)
          demo.experience.observe(sample, key: key, load: load, eligible: true)
          demo.latest = Snapshot(
            link: Link(key.name, sample), band: "5 GHz", channel: 44, wired: false,
            accessPoint: key.id, personal: true)
        }
        precondition(demo.experienceFinding == (gaps ? .gaps : .upload))
        precondition(demo.speedReport?.slowerUp == true)
        let menu = QuickMenu(model: demo, theme: theme) { _ in }
        menu.menuNeedsUpdate(menu.menu)
        let row = menu.menu.items[0]
        precondition(row.title == demo.experienceFinding?.title)
        precondition(
          row.view?.subviews.compactMap { $0 as? NSTextField }.contains {
            $0.stringValue == demo.experienceFinding?.hint
          } == true)
        content =
          index < 57
          ? AnyView(Panel(model: demo))
          : AnyView(
            ExperienceDetails(experience: demo.recentExperience, report: demo.speedReport)
              .background(Color(nsColor: .windowBackgroundColor)))
      } else if index >= 49 {
        let primary = ReconnectGrant(name: "Studio 5G", accessPoint: "02:34:56:78:90:11")!
        let second = ReconnectGrant(name: "Studio", accessPoint: "02:34:56:78:90:12")!
        var place = Place(key: primary, label: "작업실", personal: true)
        let now = model.clock
        let samples = (0..<28).map { n in
          Sample(
            time: now.addingTimeInterval(Double(n - 27) * 30), dbm: -62, local: 4,
            remote: n < 25 ? 10 : 100, quality: good)
        }
        var personal = PersonalLatency()
        for sample in samples {
          personal.observe(sample, place: place, eligible: true)
          place.record(
            Link(primary.name, sample), key: primary, portal: false, exclude: personal.exclude,
            continuous: true, delayed: personal.delayed, opened: personal.change == .opened)
        }
        var list = PlaceBook()
        list.save(place)
        if index != 54 { list.save(Place(key: second, label: second.name, personal: true)) }
        model.log = journal
        model.log.places = list
        model.log.samples = samples
        model.log.rules = Priority().rules(
          mode: .automatic, wifi: primary.name, hotspot: second.name)
        model.log.qualityOnly = true
        model.log.qualityPair = QualityPair(model.log.rules, book: list)
        model.restoreDraft()
        model.personalLatency = personal
        model.latest = Snapshot(
          link: Link(primary.name, samples.last!), band: "5 GHz", channel: 44, wired: false,
          accessPoint: primary.id, personal: true)
        model.motion.update(model.indicator, animated: false)
        precondition(model.personalTitle == "평소보다 느려요")
        precondition(model.requiresRenewal == (index == 54))
        if index == 51 {
          content = AnyView(PlacesPanel(model: model, editing: place))
        } else {
          model.page = (index == 50 || index == 52 || index == 54) ? 2 : 0
          content = AnyView(Panel(model: model))
        }
      } else if index >= 41 {
        model.log = journal
        model.placeError = ""
        model.log.places = nil
        let key = ReconnectGrant(name: "Studio 5G", accessPoint: "02:34:56:78:90:11")!
        model.log.samples = (0..<4).map { i in
          Sample(
            time: model.clock.addingTimeInterval(Double(i - 3) * 30), dbm: -58,
            local: index == 43 ? 140 : 4, remote: index == 43 || index == 44 ? 191 : 13)
        }
        model.latest = Snapshot(
          link: Link(key.name, model.log.samples.last!), band: "5 GHz", channel: 44, wired: false,
          accessPoint: key.id, personal: index != 42)
        model.motion.update(model.indicator, animated: false)
        if index == 41 || index == 42 || index == 48 {
          let suggestion = model.suggestion!
          if index == 48 {
            model.log.places = suggestion.registration(
              in: model.places, current: key, verified: key)
            model.log.reconnect = key
          }
          content = AnyView(PlacesPanel(model: model))
        } else {
          if index == 43 { precondition(model.offerSurvey) }
          if index == 44 { precondition(model.slowdown == .upstream) }
          if index == 47 { precondition(model.suggestion?.choice == .reconnect) }
          if index == 45 || index == 46 {
            model.page = 1
            model.records.section = .events
            var t = ImpactTracker()
            func delay(_ at: Int, _ origin: Bool) -> Impact? {
              t.observe(
                Link(
                  origin ? "Home" : "Home 5G",
                  Sample(
                    time: model.clock.addingTimeInterval(Double(at)), dbm: -57, local: 6,
                    remote: origin ? 190 : 12, quality: good)))
            }
            for i in [-230, -200, -170] { _ = delay(i, true) }
            _ = t.switched(
              at: model.clock.addingTimeInterval(-161), rules: rule, outcome: .changed,
              manual: false)
            for i in [-150, -120] { _ = delay(i, false) }
            model.log.impacts = [delay(-90, false)!, impact]
          }
          content = AnyView(Panel(model: model))
        }
      } else if index >= 31 {
        content = travelPreview(index, model: model, journal: journal)
      } else if (27...29).contains(index) {
        model.latest = Snapshot(
          link: Link("Home", journal.samples.last!), band: "5 GHz", channel: 44)
        model.log.home =
          index == 27
          ? nil
          : HomeRouter(
            gateway: "192.168.1.1", identifier: "uuid:demo-123", model: "ipTIME AX2004T",
            current: "Home", rules: Rules())
        let before = HomeReading(
          time: Date().addingTimeInterval(-30), connected: true, uptime: 450,
          total: ByteCount(0, 0), mac: ByteCount(0, 0))
        let after = HomeReading(
          connected: index == 28, uptime: 480, total: ByteCount(97_500_000, 17_250_000),
          mac: ByteCount(13_500_000, 1_125_000))
        model.traffic = index == 27 ? nil : HomeTraffic(after, previous: before)
        model.survey =
          index == 28
          ? ChannelSurvey(
            band: .high, channel: 44, supported: [36, 149],
            others: [.init(36, -60), .init(44, -73)]) : nil
        content = AnyView(HomePanel(model: model))
      } else if index == 6 {
        let current = RadioReading("Home", -74, protected: true)
        let other = RadioReading("Home 5G", -58, protected: true)
        model.comparison = .result(
          SignalComparison(current: current, saved: [current.name, other.name], readings: [other]))
        content = AnyView(Comparison(model: model))
      } else {
        model.records.selected = [journal.samples[24].time, journal.samples[29].time]
        model.records.section = index == 26 || index == 30 ? .events : report ? .week : .samples
        model.records.highOnly = index == 20
        model.records.sampleAnchor = index == 23 ? journal.samples[13].time : nil
        content = AnyView(Panel(model: model))
      }
      let host = NSHostingView(rootView: content)
      let rect = NSRect(
        origin: .zero,
        size: index == 6 || (27...29).contains(index) || (31...36).contains(index)
          || (39...42).contains(index) || index == 48 || index == 51 || (57...58).contains(index)
          || index == 68 || (70...78).contains(index)
          ? host.fittingSize
          : index == 44 || index == 45 || index == 49 || index == 50 || index == 54 || index == 55
            || index == 59 || index == 61 || index == 63 || index == 64 || index == 69
            || index == 79 || index >= 82
            ? Panel.defaultSize : index >= 37 ? CGSize(width: 640, height: 450) : size)
      let win = NSWindow(
        contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
      win.appearance = theme.appearance
      win.contentView = host
      host.frame = rect
      host.layoutSubtreeIfNeeded()
      win.displayIfNeeded()
      let bitmap = host.bitmapImageRepForCachingDisplay(in: rect)!
      host.cacheDisplay(in: rect, to: bitmap)
      let path = URL(fileURLWithPath: "panel-\(index).png")
      try! bitmap.representation(using: .png, properties: [:])!.write(to: path)
    }
  }

  private static func retryDemo(quality: Bool, good: Quality, lost: Quality) -> Model {
    let source = ReconnectGrant(name: "Studio", accessPoint: "02:03:04:05:06:07")!
    let target = ReconnectGrant(name: "Studio 5G", accessPoint: "02:03:04:05:06:08")!
    var book = PlaceBook()
    for key in [source, target] { book.save(Place(key: key, label: key.name, personal: true)) }
    var journal = Journal()
    journal.places = book
    let now = Date()
    if quality {
      journal.rules = Priority().rules(mode: .automatic, wifi: target.name, hotspot: source.name)
      journal.qualityPair = QualityPair(journal.rules, book: book)
      journal.qualityOnly = true
      journal.qualityHold = now.addingTimeInterval(23 * 3600)
    } else {
      journal.reconnect = source
    }
    var rows: [Impact] = []
    for hours in [30, 1] {
      let at = now.addingTimeInterval(Double(-hours * 3600))
      var t = ImpactTracker()
      for i in -3 ... -1 {
        _ = t.observe(
          Link(
            source.name,
            Sample(
              time: at.addingTimeInterval(Double(i * 30)),
              dbm: -60, local: quality ? 96 : nil, remote: quality ? 130 : nil,
              quality: quality ? good : lost)))
      }
      var receipt =
        quality
        ? t.switched(at: at, rules: journal.rules, outcome: .changed, manual: false)!
        : t.reconnected(at: at, grant: source, outcome: .changed)!
      receipt.record(.pending)
      let key = quality ? target : source
      journal.trackReview(receipt, target: key, quality: quality)
      for i in 0...2 {
        receipt = t.observe(
          Link(
            key.name,
            Sample(
              time: at.addingTimeInterval(Double(i * 30)),
              dbm: -55, local: 4, remote: 12, quality: good)))!
      }
      receipt.record(.noGain, finding: .router)
      rows.insert(receipt, at: 0)
    }
    journal.impacts = rows
    let restored = try! JSONDecoder().decode(Journal.self, from: JSONEncoder().encode(journal))
    let demo = Model(initial: restored)
    precondition((demo.log.extendedHold(now) != nil) == quality)
    precondition((demo.log.extraChecksUntil(now) != nil) == !quality)
    var changed = restored
    changed.reconnect = target
    changed.qualityPair = nil
    precondition(changed.reconnectHistory == nil && changed.qualityHistory == nil)
    precondition(changed.qualityHold == journal.qualityHold)
    let current = Sample(time: demo.clock, dbm: -59, local: 3, remote: 12, quality: good)
    demo.log.samples = [current]
    demo.latest = Snapshot(
      link: Link(source.name, current), band: "5 GHz", channel: 44, wired: false,
      accessPoint: source.id, personal: true, security: .wpa2)
    demo.page = 2
    demo.motion.update(demo.indicator, animated: false)
    return demo
  }

  private static func checkRegistration(_ journal: Journal) {
    let m = Model(initial: journal)
    var book = PlaceBook()
    let key = ReconnectGrant(name: "Cafe", accessPoint: "02:34:56:78:90:11")!
    precondition(book.save(Place(key: key, label: "서점", personal: false)))
    precondition(!m.editPlaces(book) { _ in throw CocoaError(.fileWriteOutOfSpace) })
    precondition(m.log.places == nil && m.diskError)
    precondition(m.editPlaces(book) { log in precondition(log.places == book) })
    let next = try! JSONDecoder().decode(Journal.self, from: JSONEncoder().encode(m.log))
    precondition(next.places?[key]?.label == "서점" && next.rules == journal.rules)
    precondition(
      m.editPlaces(book, portal: false) { log in precondition(log.portalEnabled == false) })
    precondition(!m.portalEnabled)
    m.switching = true
    precondition(!m.editPlaces(PlaceBook()) { _ in preconditionFailure("No save while switching") })
    precondition(m.places == book)
    let initial = Model(initial: Journal())
    initial.latest = Snapshot(
      link: Link(key.name, Sample(dbm: -56, local: 2, remote: 15)), band: "5 GHz", channel: 44,
      wired: false, accessPoint: key.id, personal: true)
    initial.clock = Date()
    let nextBook = initial.suggestion!.registration(
      in: initial.places, current: key, verified: key)!
    precondition(
      !initial.editPlaces(nextBook, addingGrant: key) { _ in throw CocoaError(.fileWriteOutOfSpace)
      })
    precondition(initial.log.reconnect == nil && initial.places.items.isEmpty)
    precondition(
      initial.editPlaces(nextBook, addingGrant: key) { log in
        precondition(log.reconnect == key && log.places == nextBook)
      })
    precondition(initial.suggestion == nil)
    var pairBook = PlaceBook()
    pairBook.save(Place(key: key, label: key.name, personal: true))
    let dest = ReconnectGrant(name: "Home", accessPoint: "02:34:56:78:90:12")!
    pairBook.save(Place(key: dest, label: dest.name, personal: true))
    var saved = Journal()
    saved.rules = Priority().rules(mode: .automatic, wifi: dest.name, hotspot: key.name)
    saved.places = pairBook
    saved.qualityOnly = true
    saved.qualityPair = QualityPair(saved.rules, book: pairBook)
    let test = Model(
      initial: try! JSONDecoder().decode(Journal.self, from: JSONEncoder().encode(saved)))
    precondition(test.qualityEnabled && !test.requiresRenewal && !test.hasDraftChanges)
    pairBook.remove(dest)
    precondition(
      test.editPlaces(pairBook) { log in
        precondition(log.qualityOnly == true && log.qualityPair == nil)
      })
    precondition(test.requiresRenewal && test.qualityEnabled)
    pairBook.save(Place(key: dest, label: dest.name, personal: true))
    precondition(test.editPlaces(pairBook) { _ in })
    precondition(test.requiresRenewal && test.hasDraftChanges)
    print("Place persistence, failed save, quality authorization and migration passed")
  }
  private static func travelPreview(_ index: Int, model: Model, journal: Journal) -> AnyView {
    let names = ["Studio 5G", "Phone", "Library", "Cafe"]
    let labels = ["작업실", "내 핫스팟", "도서관", "단골 카페"]
    let keys = names.indices.map {
      ReconnectGrant(name: names[$0], accessPoint: "02:00:00:00:00:0\($0)")!
    }
    var book = PlaceBook()
    for i in names.indices {
      var p = Place(key: keys[i], label: labels[i], personal: i < 3)
      if i == 2 { p.configure(.observe) }
      for (j, row) in journal.samples.enumerated() {
        let good = i < 2 || j % 6 != 0
        let item = Sample(
          time: row.time.addingTimeInterval(-Double(i * 4000)), dbm: -60, local: 4,
          remote: good ? row.remote : nil,
          quality: good ? row.quality : Quality(echoes: nil, lookupMS: nil))
        p.record(Link(names[i], item), key: keys[i], portal: false)
      }
      precondition(book.save(p))
    }
    var source = book[keys[0]]!
    source.configure(.backup, target: keys[1])
    precondition(book.save(source))
    model.log = journal
    model.log.places = index == 34 ? nil : book
    model.latest = Snapshot(
      link: Link(names[0], journal.samples.last!), band: "5 GHz", channel: 44, wired: false,
      accessPoint: keys[0].id, personal: true)
    model.motion.update(model.indicator, animated: false)
    if index == 35 || index == 36 {
      let current = RadioReading("Library", -76, protected: true)
      let best = RadioReading(names[0], -61, protected: true)
      model.comparison = .result(
        SignalComparison(
          current: current, saved: [current.name, best.name], readings: [best],
          history: [best.name: source.stats(model.clock)]))
      return AnyView(Comparison(model: model))
    }
    if index >= 39 {
      source.label = "자주 방문하는 아주 긴 장소 이름으로 화면 점검"
      model.placeError = "저장하지 못했어요. 저장 공간을 확인한 뒤 다시 시도하세요."
      model.log.rules.mode = .preview
      return AnyView(PlacesPanel(model: model, editing: source))
    }
    if index >= 37 {
      if index == 37 {
        var help = Assistance()
        help.observe(journal.samples.last!, portal: true)
        model.log.assistance = help
        model.motion.update(model.indicator, animated: false)
      }
      return AnyView(Panel(model: model))
    }
    return AnyView(PlacesPanel(model: model, editing: index == 33 ? source : nil))
  }

  // Menu previews contain no real network names or observations.
  private static func drawQuickPanels() {
    let scenarios = [
      "normal", "weak", "slow", "offline", "paused", "light", "missingRouter", "silentRouter",
    ]
    for scenario in scenarios {
      var journal = Journal()
      let delay = scenario == "slow"
      journal.samples = (0..<3).map { i in
        let silent = scenario == "silentRouter" || (scenario == "missingRouter" && i == 2)
        return Sample(
          time: Date().addingTimeInterval(Double(i - 2) * 30),
          dbm: scenario == "weak" ? -76 : -55, local: silent ? nil : 4,
          remote: scenario == "offline" ? nil : delay ? 175 : 10)
      }
      var assistance = Assistance()
      for sample in journal.samples { assistance.observe(sample) }
      journal.assistance = assistance
      let model = Model(initial: journal)
      model.paused = scenario == "paused"
      model.latest = Snapshot(
        link: Link("Home 5G", journal.samples.last!), band: "5 GHz", channel: 149)
      let theme: WindowTheme = scenario == "light" ? .light : .dark
      var selected: QuickCommand?
      let quick = QuickMenu(model: model, theme: theme) { selected = $0 }
      let menu = quick.menu
      quick.menuNeedsUpdate(menu)
      precondition(menu.items.count == 5 && menu.items[1].isSeparatorItem)
      let host = menu.items[0].view as! MenuSummary
      let size = host.frame.size
      precondition(menu.items[2].title == "자세히 보기" && menu.items[2].view == nil)
      precondition(menu.items[3].title == "자동 관리" && menu.items[4].submenu != nil)
      let more = menu.items[4].submenu!
      precondition(more.items.last?.title == "wiup 종료")
      let security = more.items.first { $0.representedObject as? QuickCommand == .security }
      precondition(security?.isEnabled == !model.paused)
      precondition(more.items.contains { $0.title == "관측 기록" })
      precondition(more.items.contains { $0.representedObject as? QuickCommand == .home })
      precondition(menu.items[2].representedObject as? QuickCommand == .monitor)
      menu.performActionForItem(at: 2)
      precondition(selected == .monitor)
      if ["normal", "light"].contains(scenario) {
        precondition(menu.items[0].title == "연결 정상  ·  Home 5G" && host.button == nil)
      }
      if scenario == "missingRouter" {
        precondition(host.button?.image != nil && host.button?.imagePosition == .imageOnly)
        precondition(host.button?.toolTip == "연결 상태 새로고침" && host.button?.isEnabled == true)
      }
      if scenario == "silentRouter" {
        precondition(menu.items[0].title == "연결 정상  ·  Home 5G" && host.button == nil)
      }
      if scenario == "weak" { precondition(host.button == nil) }
      if scenario == "paused" { precondition(host.button?.title == "관측 재개") }
      if scenario == "slow" { precondition(host.button == nil) }
      if scenario == "offline" {
        precondition(host.button?.title == "Wi-Fi 설정 열기" && host.button?.isEnabled == true)
        host.button?.performClick(nil)
        precondition(selected == .resolve(.wifi))
      }
      if #available(macOS 26, *), !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
        !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
      {
        precondition(host.subviews.first?.className == "NSGlassEffectView")
      }
      print("Menu verified", scenario, size)
      let rect = NSRect(origin: .zero, size: size)
      let window = NSWindow(
        contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
      window.appearance = theme.appearance
      window.contentView = host
      host.frame = rect
      host.layoutSubtreeIfNeeded()
      window.displayIfNeeded()
      let bitmap = host.bitmapImageRepForCachingDisplay(in: rect)!
      // WindowServer composes glass on screen. Export just the summary with a solid backing.
      let surface = host.subviews.first { $0.className == "NSGlassEffectView" }
      surface?.isHidden = true
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
      NSColor(white: theme == .dark ? 0.15 : 0.92, alpha: 1).setFill()
      rect.fill()
      if let surface {
        NSColor(white: theme == .dark ? 0.22 : 0.99, alpha: 1).setFill()
        NSBezierPath(roundedRect: surface.frame, xRadius: 18, yRadius: 18).fill()
      }
      host.displayIgnoringOpacity(rect, in: NSGraphicsContext.current!)
      NSGraphicsContext.restoreGraphicsState()
      surface?.isHidden = false
      let url = URL(fileURLWithPath: "quick-\(scenario).png")
      try! bitmap.representation(using: .png, properties: [:])!.write(to: url)
    }
  }

  private static func checkTabMotion() {
    let size = CGSize(width: 276, height: 34)
    func frame(_ edges: TabEdges) -> CGRect { edges.frame(in: size, count: 3, spacing: 1) }
    let width = frame(TabEdges(0)).width
    for (i, j): (CGFloat, CGFloat) in [(0, 1), (1, 2), (2, 0), (0, 2), (1, 0), (2, 1)] {
      let from = TabEdges(i)
      let move = KeyframeTimeline(initialValue: from) { from.move(to: j) }
      precondition(move.duration <= 0.4)
      let partial = move.value(time: 0.08)
      precondition(frame(partial).width > width * 1.1)
      let reverse = KeyframeTimeline(initialValue: partial) { partial.move(to: i) }
      precondition(frame(reverse.value(time: 0)) == frame(partial))
      for (path, target) in [(move, j), (reverse, i)] {
        for step in 0...60 {
          let rect = frame(path.value(time: path.duration * Double(step) / 60))
          precondition(rect.minX >= -0.001 && rect.maxX <= size.width + 0.001)
          precondition(rect.width >= width * 0.87 && rect.width <= width * 1.49)
        }
        let end = frame(path.value(time: path.duration))
        precondition(
          abs(end.midX - frame(TabEdges(target)).midX) < 0.001 && abs(end.width - width) < 0.001)
      }
    }
    print("Glass tab stretch, bounds, reversal and landing checks passed")
  }

  private static func checkNavigation(_ journal: Journal) {
    let m = Model(initial: journal)
    let t = journal.samples[0].time
    m.page = 1
    m.records.highOnly = true
    m.records.selected = [t]
    m.records.sampleAnchor = t
    m.records.week = .init(date: t, hour: 9)
    m.page = 2
    m.draftMode = .preview
    m.wifiName = "Home 5G"
    m.alternateName = "Home"
    m.showEvents()
    precondition(m.records.section == .events && m.records.highOnly)
    precondition(
      m.records.selected == [t] && m.records.sampleAnchor == t && m.records.week?.hour == 9)
    m.page = 2
    precondition(m.hasDraftChanges && m.wifiName == "Home 5G")
    m.configure { _ in throw CocoaError(.fileWriteOutOfSpace) }
    precondition(
      m.configurationFailed && m.log.rules == journal.rules
        && m.log.events.count == journal.events.count)
    precondition(m.wifiName == "Home 5G" && m.hasDraftChanges)
    m.configure { saved in precondition(saved.rules == m.draft) }
    precondition(
      !m.diskError && !m.configurationFailed && !m.hasDraftChanges && m.log.rules.mode == .preview)
    let saved = try! JSONEncoder().encode(m.log)
    let reopened = Model(initial: try! JSONDecoder().decode(Journal.self, from: saved))
    precondition(reopened.wifiName == "Home 5G" && reopened.alternateName == "Home")
    precondition(reopened.draft == m.log.rules && reopened.ssid == nil)
    reopened.refreshMissingName()
    precondition(!reopened.readingName && reopened.ssid == nil)
    m.wifiName = "Unsaved"
    m.restoreDraft()
    precondition(m.wifiName == "Home 5G")
    m.records.prune(journal, elevated: [])
    precondition(m.records.selected.isEmpty && m.records.sampleAnchor == nil)
    m.records.reset()
    precondition(!m.records.highOnly && m.records.week == nil)
    print("Navigation, draft, save failure, retry and reset checks passed")
  }

  // Exercise the real host window without starting the agent or using its saved frame.
  private static func checkWindow(_ model: Model) {
    let key = "wiup.Preview." + UUID().uuidString
    defer { NSWindow.removeFrame(usingName: key) }
    let window = AppDelegate.makeWindow(model: model, theme: .dark, frameName: key)
    precondition(window.styleMask.contains(.resizable))
    precondition(window.contentMinSize == CGSize(width: 640, height: 450))
    for size in [Panel.defaultSize, window.contentMinSize, CGSize(width: 760, height: 560)] {
      window.setContentSize(size)
      window.contentView?.layoutSubtreeIfNeeded()
      precondition(window.contentView?.frame.size == size, "Unexpected content size")
    }
    window.center()
    let expected = window.frame
    window.saveFrame(usingName: key)
    window.setFrameAutosaveName("")
    window.close()
    let reopened = AppDelegate.makeWindow(model: model, theme: .light, frameName: key)
    precondition(reopened.frame == expected, "Saved window geometry was not restored")
    reopened.setFrameAutosaveName("")
    reopened.close()
    print("Window size and position restored", expected)
  }

  private static func drawStrip() {
    let bitmap = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 384, pixelsHigh: 144, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGraphicsContext.current!.cgContext.scaleBy(x: 2, y: 2)
    for (index, bg) in [NSColor(white: 0.14, alpha: 1), NSColor(white: 0.95, alpha: 1)].enumerated()
    {
      let y = CGFloat(index * 36)
      bg.setFill()
      NSRect(x: 0, y: y, width: 192, height: 36).fill()
      for (k, state) in Indicator.allCases.enumerated() {
        let icon = WiupSymbol.image(state, ink: index == 0 ? .white : .black)
        icon.draw(in: NSRect(x: CGFloat(15 + k * 48), y: y + 9, width: 18, height: 18))
      }
    }
    NSGraphicsContext.restoreGraphicsState()
    try! bitmap.representation(using: .png, properties: [:])!.write(
      to: URL(fileURLWithPath: "menu-icons.png"))
  }
}
