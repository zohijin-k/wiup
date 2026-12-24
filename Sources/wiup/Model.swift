import AppKit
import CoreLocation
import ServiceManagement
import SwiftUI
import WiupCore

struct LogEntry: Codable, Identifiable {
  let id: UUID
  let time: Date
  let message: String
  init(_ message: String) {
    self.message = message
    time = Date()
    id = UUID()
  }
}

struct Journal: Codable {
  var samples: [Sample] = []
  var weekly: WeeklyHistory?
  var events: [LogEntry] = []
  var impacts: [Impact]?
  var speed: Speed?
  var rules = Rules()
  var lastAction: Date?
  var assistance: Assistance?
  var home: HomeRouter?
  var places: PlaceBook?
  var portalEnabled: Bool?
  var reconnectHistory: RetryHistory?
  var qualityHistory: RetryHistory?
  var holds: HoldHistory?
  var reconnect: ReconnectGrant? {
    didSet { if oldValue != reconnect { reconnectHistory = nil } }
  }
  var priority: [Connection]?
  var qualityOnly: Bool?
  var qualityPair: QualityPair? {
    didSet { if oldValue != qualityPair { qualityHistory = nil } }
  }
  var qualityHold: Date?

  mutating func trackReview(_ receipt: Impact, target: ReconnectGrant, quality: Bool) {
    if quality, receipt.origin == .automatic, qualityPair?.target == target {
      if qualityHistory == nil { qualityHistory = RetryHistory() }
      qualityHistory?.track(receipt)
    } else if !quality, receipt.origin == .reconnect, reconnect == target {
      if reconnectHistory == nil { reconnectHistory = RetryHistory() }
      reconnectHistory?.track(receipt)
    }
  }

  func extraChecksUntil(_ now: Date) -> Date? {
    guard reconnect != nil else { return nil }
    return reconnectHistory?.adjustment(for: .reconnect, in: impacts ?? [], at: now)
  }

  func extendedHold(_ now: Date) -> Date? {
    guard qualityPair != nil,
      let end = qualityHistory?.adjustment(for: .automatic, in: impacts ?? [], at: now),
      end > (qualityHold ?? .distantPast)
    else { return nil }
    return end
  }
}

struct Disk {
  private static let directory = URL.applicationSupportDirectory.appending(path: "WAVI")
  private static let url = directory.appending(path: "history.json")
  static func save(_ data: Journal) throws {
    try FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    try JSONEncoder().encode(data).write(to: url, options: .atomic)
  }
  static func load() -> Journal {
    (try? JSONDecoder().decode(Journal.self, from: Data(contentsOf: url))) ?? Journal()
  }
}

@MainActor final class Model: NSObject, ObservableObject, CLLocationManagerDelegate {
  @Published var log: Journal
  @Published var latest: Snapshot?
  @Published var paused = false
  @Published var busy = ""
  @Published var notice = ""
  @Published var diskError = false
  @Published var switching = false
  @Published private(set) var repairing = false
  @Published private(set) var reconnecting = false
  @Published var reconnectRequest: ReconnectGrant?
  @Published var reconnectHint: String = ""
  @Published var survey: ChannelSurvey?
  @Published var surveyError = ""
  private var reconnectPolicy = ReconnectPolicy()
  private var surveyGeneration = 0
  let motion = IndicatorMotion()
  private var securityNotice = SecurityNotice()
  @Published var showingSecurity = false
  var canShowSecurity: Bool {
    !paused && !showingHome && !showingPlaces && comparison == nil && !switching
  }
  func securityReport(at now: Date) -> SecurityReport? {
    guard !paused, !switching, let latest, let mode = latest.security,
      SecurityReport.isFresh(latest.link.sample.time, at: now)
    else { return nil }
    let check = SecurityCheck(mode: mode, key: currentKey, book: places)
    let login = SecurityReport.Login(
      enabled: portalEnabled,
      evidence: latest.portal,
      repeated: currentKey != nil && currentKey == lastScheduledKey
        && log.assistance?.current(at: now) == .portal)
    return SecurityReport(
      check: check, sampledAt: latest.link.sample.time, login: login, needsAccess: needsAccess)
  }
  var protection: SecurityCheck? {
    guard !paused, let latest, let mode = latest.security,
      SecurityReport.isFresh(latest.link.sample.time, at: clock)
    else { return nil }
    return SecurityCheck(mode: mode, key: currentKey, book: places)
  }
  var alertEpisode: UUID? {
    if let alert = protection?.warning {
      return securityNotice.warning == alert ? securityNotice.episode : nil
    }
    return log.assistance?.episode
  }
  var openLoginAvailable: Bool {
    protection?.mode == .open && log.assistance?.current(at: clock) == .portal && currentKey != nil
      && currentKey == lastScheduledKey && portalEnabled
  }
  var remedy: Remedy? {
    guard !paused, !switching else { return nil }
    return protection?.warning ?? log.assistance?.current(at: clock)
  }
  var tcpReached: Bool { log.assistance?.tcpReached == true && monitor.advice == .offline }
  var indicator: Indicator {
    Indicator.resolve(monitor, paused: paused, repairing: repairing, remedy: remedy)
  }
  private var macTrend = MacTrafficTrend()
  var slowdown: Slowdown? {
    guard !paused, !repairing, remedy == nil, !tcpReached, !probeAgain,
      timer == nil || currentKey == lastScheduledKey, !(currentKey.map(places.isTarget) ?? false)
    else { return nil }
    return Slowdown.detect(
      monitor, mac: macTrend.hint, home: homeTrend.hint, survey: survey,
      band: latest?.band ?? "", channel: latest?.channel ?? 0, now: clock)
  }
  var offerSurvey: Bool {
    slowdown == .local && currentKey != nil
      && ChannelSurvey.Band(rawValue: latest?.band ?? "") != nil
  }
  @Published var draftQuality = false
  var wantsQuality: Bool { draftMode == .automatic && draftQuality }
  var draftPair: QualityPair? {
    priority.preferred == .wifi ? QualityPair(draft, book: places) : nil
  }
  var qualityEnabled: Bool { log.rules.mode == .automatic && log.qualityOnly == true }
  private var approvedPair: QualityPair? {
    guard qualityEnabled, Priority(log.priority).preferred == .wifi,
      let pair = log.qualityPair, pair == QualityPair(log.rules, book: places)
    else { return nil }
    return pair
  }
  var requiresRenewal: Bool { qualityEnabled && approvedPair == nil }
  private var choice = ChoicePolicy()
  private var review: ActionReview?
  @Published var watch = EarlyWatch()
  var earlySignal: EarlyWatch.Signal? {
    guard let signal = watch.signal, let key = currentKey, watch.key == key,
      !paused, !repairing, !probeAgain, remedy == nil, !places.isTarget(key),
      experienceFinding == nil, personalTitle == nil, slowdown == nil,
      monitor.advice == .stable || monitor.advice == .weakButResponsive,
      monitor.recent.last?.time == watch.time
    else { return nil }
    return signal
  }
  private var coverageKey: ReconnectGrant?
  private var excludeThrough = Date.distantPast
  @Published private(set) var decision = ChoicePolicy.Decision.stay
  // The last ordinary switch was held because this Mac appeared to be in use.
  @Published private(set) var lastHold: ActivityHold?
  @Published var personalLatency = PersonalLatency()
  @Published var experience = Experience()
  var recentExperience: Experience? {
    guard !paused, !repairing, !probeAgain, !tcpReached, remedy == nil,
      let key = currentKey, key == experience.key, !places.isTarget(key),
      let time = experience.time, monitor.recent.last?.time == time,
      (0...90).contains(clock.timeIntervalSince(time))
    else { return nil }
    return experience
  }
  var experienceFinding: Experience.Finding? {
    guard let issue = recentExperience?.finding,
      !(qualityEnabled && decision == .protect && slowdown != nil)
    else { return nil }
    switch monitor.advice {
    case .stable, .weakButResponsive, .unstable, .internetSlow: break
    default: return nil
    }
    switch slowdown {
    case .upstream, .macUpload, .macDownload: return issue.isTransfer ? issue : nil
    case nil:
      return issue.isTransfer || (monitor.alert == nil && personalTitle == nil) ? issue : nil
    default: return nil
    }
  }
  var personalDetail: String? {
    guard !paused, !repairing, remedy == nil, !probeAgain, slowdown == nil, !tcpReached,
      !monitor.recent.isEmpty, personalLatency.delayed, let key = currentKey,
      key == personalLatency.key,
      !places.isTarget(key), let usual = personalLatency.reference?.median,
      let s = monitor.recent.last, s.time == personalLatency.last, let current = s.remote,
      monitor.alert == nil, monitor.advice != .routerSlow, monitor.advice != .internetSlow
    else { return nil }
    return "평소 \(Int(usual.rounded())) ms · 지금 \(Int(current.rounded())) ms"
  }
  var confirmingRecovery: Bool {
    guard let x = monitor.recent.last?.remote, let low = personalLatency.reference?.low else {
      return false
    }
    return x <= low
  }
  var personalTitle: String? {
    guard personalDetail != nil else { return nil }
    if confirmingRecovery {
      return "응답 회복 확인 중"
    }
    return "평소보다 느려요"
  }
  var securityStatus: String? {
    guard let check = protection, check.warning == nil, !repairing, remedy == nil,
      monitor.advice == .stable || monitor.advice == .weakButResponsive
    else { return nil }
    if check.differentRadio { return "다른 접속 지점 · 관측만" }
    if check.mode == .unknown { return "보안 미확인 · 관측만" }
    return nil
  }
  var indicatorText: String {
    if paused { return "관측 일시 정지" }
    if reconnecting { return "같은 Wi-Fi 재연결 중" }
    if repairing { return "연결 전환 중" }
    if let remedy { return remedy.title }
    if tcpReached { return "외부 연결 확인됨" }
    if monitor.advice == .offline { return "연결을 다시 확인하고 있어요" }
    if let securityStatus { return securityStatus }
    if let signal = earlySignal { return signal.kind.title }
    return experienceFinding?.title ?? personalTitle ?? slowdown?.title ?? monitor.statusTitle
  }
  var nextStep: String {
    if paused { return "관측을 재개하면 자동 관리도 다시 시작해요." }
    if reconnecting { return "이 Mac에서 연결을 다시 확인하고 있어요." }
    if repairing { return "Wi-Fi 연결과 인터넷 응답을 확인하고 있어요." }
    if let remedy { return remedy.instruction }
    if monitor.recent.isEmpty && sample == nil { return "Wi-Fi 연결을 확인하고 있어요." }
    if tcpReached { return "응답 시간은 측정하지 못했지만 외부 연결은 돼요." }
    if monitor.advice == .offline { return "wiup이 다시 확인할게요. 지금은 할 일이 없어요." }
    if let key = currentKey, places.isTarget(key) {
      return "비상용으로 등록한 Wi-Fi예요. 핫스팟이라면 모바일 데이터를 쓰고 있어요."
    }
    if qualityEnabled && decision == .protect && slowdown != nil {
      return "오디오나 전송 상태를 확인 중이에요. 작업을 보호하기 위해 전환을 보류해요."
    }
    if securityStatus != nil && protection?.mode == .unknown {
      return "Wi-Fi 설정에서 보안 방식을 확인하세요. 확인될 때까지 wiup은 연결을 바꾸지 않아요."
    }
    if protection?.differentRadio == true && securityStatus != nil {
      return "같은 이름의 새 접속 지점이에요. wiup은 관측만 해요. 공식 Wi-Fi인지 확인하세요."
    }
    if let signal = earlySignal { return signal.detail }
    if let issue = experienceFinding {
      return [experience.evidence, issue.hint].compactMap { $0 }.joined(separator: " · ")
    }
    if let detail = personalDetail { return detail + " · 연결을 유지하고 다음 응답을 확인할게요." }
    if let slowdown { return slowdown.guidance }
    if monitor.alert != nil { return "지연이 반복돼서 wiup이 계속 지켜보고 있어요." }
    return monitor.nextStep
  }
  var menuTitle: String {
    if securityStatus == nil && earlySignal == nil && experienceFinding == nil
      && personalTitle == nil && !paused
      && !repairing && remedy == nil
      && monitor.advice == .weakButResponsive
    {
      return "연결 정상 · 신호 약함"
    }
    return indicatorText
  }
  @Published var login = SMAppService.mainApp.status == .enabled
  @Published var loginHint = ""
  func setLogin(_ value: Bool) {
    do {
      if value {
        try SMAppService.mainApp.register()
      } else {
        try SMAppService.mainApp.unregister()
      }
      loginHint =
        SMAppService.mainApp.status == .requiresApproval ? "시스템 설정에서 로그인 항목을 허용해 주세요." : ""
    } catch { loginHint = "로그인 항목을 변경하지 못했어요." }
    login = SMAppService.mainApp.status == .enabled
  }
  @Published var page = 0
  @Published var showingHome = false
  private var placeSession = 0
  @Published var showingPlaces = false {
    didSet { if showingPlaces != oldValue { placeSession += 1 } }
  }
  @Published var placeError = ""
  private var backupPolicy = BackupPolicy()
  private var portalCheck = PortalCheck()
  private var lastScheduledKey: ReconnectGrant?
  private var travelGeneration = 0
  private var probeAgain = false
  var places: PlaceBook { log.places ?? PlaceBook() }
  var currentKey: ReconnectGrant? { ssid == nil || sample?.active != true ? nil : latest?.key }
  var currentPlace: Place? { places[currentKey] }
  var hasPlaceRule: Bool { !places.usesDefault(currentKey, name: ssid) }
  var portalEnabled: Bool { log.portalEnabled ?? true }
  var suggestion: Setup? {
    guard !paused, let sample, (0...90).contains(clock.timeIntervalSince(sample.time)) else {
      return nil
    }
    return Setup(
      key: currentKey, personal: latest?.personal == true, wired: latest?.wired,
      sample: sample, rules: log.rules, book: places, grant: log.reconnect,
      loginPending: probeAgain || remedy == .portal)
  }
  func applySetup(_ proposal: Setup) {
    guard showingPlaces, busy.isEmpty, !switching, !needsAccess, proposal == suggestion else {
      return
    }
    placeError = ""
    busy = "추천 설정 확인 중"
    let generation = travelGeneration
    let token = placeSession
    queue.async { [adapter] in
      let verified = proposal.choice == .reconnect ? adapter.grantForCurrent() : nil
      let current = adapter.currentKey()
      DispatchQueue.main.async {
        self.busy = ""
        guard self.showingPlaces, self.placeSession == token else { return }
        guard !self.needsAccess, self.travelGeneration == generation, self.suggestion == proposal,
          let next = proposal.registration(in: self.places, current: current, verified: verified)
        else {
          self.placeError = "연결과 저장된 Wi-Fi를 다시 확인하세요. 직접 설정으로 관측만 등록할 수도 있어요."
          return
        }
        if self.editPlaces(next, addingGrant: verified) {
          self.reconnectHint = ""
          self.notice =
            proposal.choice == .reconnect ? "이 Wi-Fi에 자동 복구를 켰어요." : "이 Wi-Fi의 품질을 기록할게요."
        }
      }
    }
  }
  func editPlaces(
    _ book: PlaceBook, portal: Bool? = nil, addingGrant: ReconnectGrant? = nil,
    write: (Journal) throws -> Void = Disk.save
  ) -> Bool {
    guard !switching else {
      placeError = "연결 확인이 끝나면 다시 저장하세요."
      return false
    }
    let clearLoginAlert = timer != nil && portal == false && log.assistance?.remedy == .portal
    var updated = log
    updated.places = book
    if let grant = log.reconnect, places[grant] != nil, book[grant] == nil {
      updated.reconnectHistory = nil
    }
    if let key = currentKey, places[key] == nil, let mode = latest?.security {
      updated.places?.learnSecurity(mode, key: key)
    }
    if let pair = updated.qualityPair, pair != QualityPair(updated.rules, book: book) {
      updated.qualityPair = nil
    }
    if let addingGrant {
      guard updated.reconnect == nil, book[addingGrant]?.personal == true,
        suggestion?.choice == .reconnect, currentKey == addingGrant
      else {
        placeError = "설정이 바뀌었어요. 추천을 다시 확인하세요."
        return false
      }
      updated.reconnect = addingGrant
    }
    if let portal {
      updated.portalEnabled = portal
      if !portal, updated.assistance?.remedy == .portal { updated.assistance = nil }
    }
    do { try write(updated) } catch {
      placeError = "저장하지 못했어요. 저장 공간을 확인한 뒤 다시 시도하세요."
      diskError = true
      return false
    }
    log = updated
    choice = ChoicePolicy()
    decision = .stay
    if currentPlace == nil { personalLatency = PersonalLatency() }
    placeError = ""
    diskError = false
    policy = Policy()
    backupPolicy = BackupPolicy()
    reconnectPolicy = ReconnectPolicy()
    if portal != nil {
      portalCheck = PortalCheck()
      probeAgain = portal == true
      if clearLoginAlert { Alerts.shared.clear() }
    }
    redraw?()
    return true
  }
  private func resetTravel() {
    securityNotice = SecurityNotice()
    travelGeneration += 1
    backupPolicy = BackupPolicy()
    portalCheck = PortalCheck()
    probeAgain = false
    lastScheduledKey = nil
    macTrend = MacTrafficTrend()
    choice = ChoicePolicy()
    decision = .stay
    personalLatency = PersonalLatency()
    experience = Experience()
    sessionTest = nil
    stopReview()
    watch = EarlyWatch()
    coverageKey = nil
  }
  @Published var traffic: HomeTraffic?
  @Published private(set) var homeTrend = HomeTrend()
  private var scheduledReading: HomeReading?
  @Published var homeIssue: HomeClient.Failure?
  private var linkAtStartup = false
  private var lastHomeNetwork: String?
  private var homeGeneration = 0

  func resetHomeReading() {
    homeGeneration += 1
    lastHomeNetwork = nil
    scheduledReading = nil
    homeTrend = HomeTrend()
    traffic = nil
    homeIssue = nil
  }
  func unlinkHome() {
    guard busy.isEmpty else { return }
    resetHomeReading()
    log.home = nil
    linkAtStartup = false
    save()
  }

  private func useHome(_ result: Result<HomeClient.Report, Error>, name: String) {
    switch result {
    case .success(let report):
      let previous = lastHomeNetwork == name && log.home == report.router ? traffic?.latest : nil
      if lastHomeNetwork != name {
        scheduledReading = nil
        homeTrend = HomeTrend()
      }
      if log.home == nil { log.home = report.router }
      lastHomeNetwork = name
      traffic = HomeTraffic(report.reading, previous: previous)
      homeIssue = nil
    case .failure(let error):
      resetHomeReading()
      homeIssue = error as? HomeClient.Failure ?? .notAvailable
    }
  }
  func linkOrRefreshHome() {
    guard busy.isEmpty, !paused, !needsAccess, let name = ssid else { return }
    guard protection?.permitsChange == true, let key = currentKey else {
      notice = "접속 지점과 보안 방식을 확인한 뒤 집 공유기를 연결하세요."
      return
    }
    let book = places
    busy = "집 공유기 확인 중"
    let generation = homeGeneration
    let home = log.home
    let rules = log.rules
    queue.async { [adapter] in
      let result = Result {
        guard adapter.permitsCurrent(key, in: book) else { throw HomeClient.Failure.away }
        return try HomeClient.read(home, expected: name, rules: rules)
      }
      DispatchQueue.main.async {
        self.busy = ""
        guard self.homeGeneration == generation, !self.paused, self.ssid == name else { return }
        self.useHome(result, name: name)
        if home == nil && self.log.home != nil { self.save() }
      }
    }
  }
  let records = RecordsState()
  func showEvents() {
    records.eventAnchor = nil
    records.section = .events
    page = 1
  }
  @Published var draftMode = Mode.monitor
  @Published var priority = Priority()
  @Published var wifiName = ""
  @Published var alternateName = ""
  @Published private(set) var highLatency: Set<Date> = []
  var draft: Rules { priority.rules(mode: draftMode, wifi: wifiName, hotspot: alternateName) }
  @Published private(set) var configurationFailed = false
  var hasDraftChanges: Bool {
    priority != Priority(log.priority) || log.rules != draft || wantsQuality != qualityEnabled
      || (wantsQuality && draftPair != nil && log.qualityPair != draftPair)
  }
  func restoreDraft() {
    configurationFailed = false
    draftMode = log.rules.mode
    draftQuality = qualityEnabled
    priority = Priority(log.priority)
    wifiName = priority.preferred == .wifi ? log.rules.target : log.rules.source
    alternateName = priority.preferred == .wifi ? log.rules.source : log.rules.target
  }
  @Published private(set) var readingName = false
  private var nameRequest: Task<Void, Never>?
  var access: String {
    switch manager.authorizationStatus {
    case .denied, .restricted: return "위치 설정 열기"
    case .notDetermined: return "Wi-Fi 이름 표시"
    default: return readingName ? "이름 확인 중…" : "이름 다시 확인"
    }
  }
  @Published var clock = Date()
  // Keep the global timeline intact. The live panel must not carry old venue failures forward.
  private var sessionStart: Date?
  var sessionRows: [Sample] {
    guard let sessionStart else { return log.samples }
    return Array(log.samples.suffix(40).filter { $0.time >= sessionStart })
  }
  private var sessionTest: (key: ReconnectGrant?, speed: Speed)?
  var sessionSpeed: Speed? {
    if let speed = currentPlace?.latestTest,
      (0...604800).contains(clock.timeIntervalSince(speed.time))
    {
      return speed
    }
    if let test = sessionTest, test.key == currentKey,
      (0...604800).contains(clock.timeIntervalSince(test.speed.time))
    {
      return test.speed
    }
    return timer == nil ? log.speed : nil
  }
  var speedReport: SpeedComparison? {
    guard let speed = sessionSpeed else { return nil }
    return currentPlace?.comparison(for: speed) ?? SpeedComparison(speed, previous: [])
  }
  private var silentRouters = SilentRouters()
  var monitor: Monitor {
    Monitor(
      sessionRows, now: clock, paused: paused, silentRouter: silentRouters.contains(ssid))
  }
  private let manager = CLLocationManager()
  private var timer: Timer?
  private var policy = Policy()
  private var tracker = ImpactTracker()
  private var joinedAt: Date?
  private func storeImpact(_ value: Impact?) {
    guard var value else { return }
    var history = log.impacts ?? []
    if let previous = history.firstIndex(where: { $0.id == value.id }) {
      if let follow = history[previous].followUp {
        value.record(follow, finding: history[previous].finding)
      }
      history[previous] = value
    } else {
      history.insert(value, at: 0)
    }
    log.impacts = Array(history.prefix(100))
  }
  private func stopReview() {
    if let review, let i = log.impacts?.firstIndex(where: { $0.id == review.id }) {
      log.impacts?[i].record(.interrupted)
    }
    review = nil
  }
  private func beginReview(_ impact: Impact?, target: ReconnectGrant?, quality: Bool = false) {
    stopReview()
    guard var impact else { return }
    if impact.result == .checking, impact.origin != .manual, impact.origin != .unassisted {
      if let target {
        review = ActionReview(target: target, receipt: impact, qualitySwitch: quality)
        impact.record(.pending)
        log.trackReview(impact, target: target, quality: quality)
      } else {
        impact.record(.interrupted)
      }
    }
    storeImpact(impact)
  }
  private func evaluateReview(_ sample: Sample, key: ReconnectGrant?, receipt: Impact?) {
    guard var follow = review else { return }
    let result = follow.observe(sample, key: key, receipt: receipt)
    review = result == .pending ? follow : nil
    guard result != .pending, let i = log.impacts?.firstIndex(where: { $0.id == follow.id }),
      let item = log.impacts?[i]
    else { return }
    log.impacts?[i].record(result, finding: follow.finding)
    let name = follow.qualitySwitch ? "품질 전환" : item.origin.title
    if follow.qualitySwitch && result == .sustained { log.qualityHold = nil }
    var note = ""
    if result == .noGain {
      if follow.qualitySwitch, let until = log.extendedHold(sample.time) {
        note =
          " · 개선 부족 2회로 " + until.formatted(date: .abbreviated, time: .shortened) + "까지 품질 전환 보류"
      } else if follow.qualitySwitch {
        note = " · 24시간 재시도 보류"
      } else if item.origin == .reconnect, log.extraChecksUntil(sample.time) != nil {
        note = " · 개선 부족 2회로 무응답 5회 확인 후 재연결"
      }
    }
    event(name + " · " + (follow.finding?.title ?? result.title) + note)
  }
  private let queue = DispatchQueue(label: "app.wiup.agent", qos: .utility)
  private let adapter = MacAdapter()
  var redraw: (() -> Void)?
  var sample: Sample? { latest?.link.sample }
  var ssid: String? {
    // Synthetic previews have no live sampler or permission request.
    if timer != nil && needsAccess { return nil }
    return latest?.link.name
  }

  init(initial: Journal = Disk.load()) {
    log = initial
    highLatency = LatencyHistory.elevated(initial.samples)
    super.init()
    if var items = initial.impacts {
      for index in items.indices { items[index].interrupt() }
      log.impacts = items
    }
    restoreDraft()
    if log.weekly == nil { log.weekly = WeeklyHistory(initial.samples) }
    manager.delegate = self
  }
  func start() {
    linkAtStartup = log.home == nil && CommandLine.arguments.contains("--link-home-router")
    sampleNow(scheduled: true)
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(woke), name: NSWorkspace.didWakeNotification, object: nil)
    timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.sampleNow(scheduled: true) }
    }
    timer?.tolerance = 3
  }
  func resolve(_ destination: Remedy.Destination) {
    guard remedy?.destination == destination || (destination == .login && openLoginAvailable) else {
      return
    }
    switch destination {
    case .compare:
      if comparison == nil && !showingHome { compareSignals() }
    case .router:
      if comparison == nil && !showingPlaces { showingHome = true }
    case .location: giveAccess()
    case .login:
      guard portalEnabled, let key = currentKey, key == lastScheduledKey,
        adapter.currentKey() == key, adapter.currentSecurity() == latest?.security
      else {
        notice = "연결이 바뀌었어요. 현재 Wi-Fi를 다시 확인할게요."
        sampleNow(scheduled: true)
        return
      }
      if !NSWorkspace.shared.open(URL(string: "http://captive.apple.com/hotspot-detect.html")!) {
        notice = "Wi-Fi 설정에서 이 망을 다시 선택해 주세요."
      }
    case .wifi:
      if !openWiFiSettings() { notice = "시스템 설정에서 Wi-Fi를 열어 주세요." }
    }
  }
  func openWiFiSettings() -> Bool {
    NSWorkspace.shared.open(
      URL(string: "x-apple.systempreferences:com.apple.wifi-settings-extension")!)
  }
  func togglePause() {
    guard !switching else { return }
    resetTravel()
    showingSecurity = false
    paused.toggle()
    policy = Policy()
    notice = ""
    if paused {
      reconnectRequest = nil
      cancelNameRead()
      resetHomeReading()
      log.assistance?.interrupt()
      reconnectPolicy = ReconnectPolicy()
      clearSurvey()
      storeImpact(tracker.interrupt())
      Alerts.shared.clear()
      save()
    } else {
      sampleNow(scheduled: true)
    }
    redraw?()
  }
  @Published var comparison: ComparisonState?
  var needsAccess: Bool {
    switch manager.authorizationStatus {
    case .notDetermined, .denied, .restricted: return true
    default: return false
    }
  }

  func compareSignals() {
    guard !paused, busy.isEmpty, !showingPlaces else { return }
    guard !needsAccess else {
      comparison = .access
      return
    }
    policy = Policy()
    comparison = .searching
    let known = places
    busy = "주변 Wi-Fi 확인 중"
    queue.async { [adapter] in
      let result = adapter.compare(known)
      DispatchQueue.main.async {
        self.busy = ""
        guard self.comparison == .searching else { return }
        self.comparison = self.needsAccess ? .access : result
      }
    }
  }

  func confirmSwitch(_ survey: SignalComparison, target: String) {
    guard !paused, busy.isEmpty, !diskError, !needsAccess, protection?.permitsChange == true,
      comparison == .result(survey),
      let rules = survey.oneTimeRules(
        confirmedTarget: target, now: Date(), lastAction: log.lastAction)
    else {
      comparison = .failed("지금은 전환할 수 없어요. 잠시 후 다시 비교해 주세요.")
      return
    }
    comparison = nil
    notice = ""
    policy = Policy()
    runRecovery(rules, oneTime: true, selection: survey)
  }

  func giveAccess() {
    if manager.authorizationStatus == .notDetermined {
      manager.requestWhenInUseAuthorization()
    } else if manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted {
      if let url = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")
      {
        NSWorkspace.shared.open(url)
      }
    } else {
      refreshMissingName()
    }
  }

  private func cancelNameRead() {
    nameRequest?.cancel()
    nameRequest = nil
    readingName = false
  }

  // Read only the current SSID. A display retry must never count as an
  // observation, trigger a switch, prompt for access or use a saved rule as a guess.
  func refreshMissingName() {
    guard timer != nil, !paused, !switching, !needsAccess,
      !readingName, let snapshot = latest, snapshot.link.name == nil
    else { return }
    readingName = true
    nameRequest = Task { [weak self, adapter] in
      for delay in [0, 400, 1200] {
        if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
        guard !Task.isCancelled, let self else { return }
        if self.needsAccess { break }
        let name = await Task.detached(priority: .utility) { adapter.current() }.value
        guard !Task.isCancelled else { return }
        if let name, !self.needsAccess {
          self.latest = Snapshot(
            link: Link(name, snapshot.link.sample), band: snapshot.band,
            channel: snapshot.channel, wired: snapshot.wired, security: snapshot.security)
          break
        }
      }
      guard !Task.isCancelled else { return }
      self?.readingName = false
      self?.nameRequest = nil
      self?.redraw?()
    }
  }

  nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    Task { @MainActor in
      guard self.timer != nil else { return }
      self.objectWillChange.send()
      if self.needsAccess {
        self.resetTravel()
        self.cancelNameRead()
        self.clearSurvey()
        self.reconnectRequest = nil
        self.reconnectPolicy = ReconnectPolicy()
        self.resetHomeReading()
        if self.comparison != nil { self.comparison = .access }
        if let snapshot = self.latest {
          self.latest = Snapshot(
            link: Link(nil, snapshot.link.sample), band: snapshot.band,
            channel: snapshot.channel, wired: snapshot.wired, security: snapshot.security)
        }
        self.policy = Policy()
      } else {
        self.refreshMissingName()
        if self.comparison == .access { self.compareSignals() }
      }
      self.redraw?()
    }
  }
  func save() {
    do {
      try Disk.save(log)
      diskError = false
    } catch { diskError = true }
    redraw?()
  }
  func event(_ text: String) {
    log.events.insert(LogEntry(text), at: 0)
    log.events = Array(log.events.prefix(100))
  }
  func resetHistory() {
    resetTravel()
    log.places?.clearHistory()
    records.reset()
    resetHomeReading()
    log.events = []
    log.impacts = nil
    log.holds = nil
    log.reconnectHistory = nil
    log.qualityHistory = nil
    tracker = ImpactTracker()
    reconnectPolicy = ReconnectPolicy()
    clearSurvey()
    log.samples = []
    log.weekly = WeeklyHistory()
    highLatency = []
    log.assistance = nil
    Alerts.shared.clear()
    log.speed = nil
    notice = "기록을 지웠어요"
    save()
  }
  var canSaveDraft: Bool {
    busy.isEmpty && (!wantsQuality || draftPair != nil)
      && draft.canSave(hasCurrentName: !needsAccess && ssid != nil)
  }
  func configure(write: (Journal) throws -> Void = Disk.save) {
    guard canSaveDraft else { return }
    var next = log
    next.rules = draft
    next.priority = priority.order
    next.qualityOnly = wantsQuality ? true : nil
    next.qualityPair = wantsQuality ? draftPair : nil
    let message = wantsQuality ? "연결 품질에 따라 전환해요." : "\(next.rules.mode.rawValue) 모드를 설정했어요"
    next.events = Array(([LogEntry(message)] + next.events).prefix(100))
    do {
      try write(next)
    } catch {
      diskError = true
      configurationFailed = true
      redraw?()
      return
    }
    log = next
    choice = ChoicePolicy()
    decision = .stay
    lastHold = nil
    backupPolicy = BackupPolicy()
    reconnectPolicy = ReconnectPolicy()
    diskError = false
    policy = Policy()
    notice = message
    restoreDraft()
    if log.rules.mode != .preview { page = 0 }
    redraw?()
  }
  @objc private func woke() {
    resetTravel()
    resetHomeReading()
    clock = Date()
    reconnectRequest = nil
    log.assistance?.interrupt()
    reconnectPolicy = ReconnectPolicy()
    clearSurvey()
    storeImpact(tracker.interrupt())
    Alerts.shared.clear()
    comparison = nil
    policy = Policy()
    redraw?()
    sampleNow(scheduled: true)
  }
  func sampleNow(scheduled: Bool = false, completion: (@MainActor (Sample) -> Void)? = nil) {
    guard busy.isEmpty, !paused else { return }
    busy = "연결 확인 중"
    let home = log.home
    let rules = log.rules
    let pairing = linkAtStartup
    let generation = homeGeneration
    let session = travelGeneration
    let previousKey = lastScheduledKey
    let verifyPortal = scheduled && portalEnabled && !needsAccess
    let repeated = probeAgain
    let book = places
    let includeHome = scheduled && !needsAccess && (home != nil || pairing)
    queue.async { [adapter] in
      var reading = adapter.measure(confirmOutage: scheduled)
      if scheduled, rules.mode == .automatic, reading.link.name == rules.source,
        QualityPair.wirelessDelay(reading.link.sample)
      {
        reading.audioIdle = AudioActivity.idle()
      }
      if verifyPortal, reading.link.sample.active, reading.wired == false, let key = reading.key,
        repeated || reading.link.sample.remote == nil || (key != previousKey && !reading.personal)
      {
        reading.portal = PortalProbe.check()
        if adapter.currentKey() != key || adapter.currentSecurity() != reading.security {
          reading = Snapshot(
            link: Link(nil, Sample(dbm: nil, local: nil, remote: nil, active: false)),
            band: "Wi-Fi", channel: 0)
        }
      }
      let snapshot = reading
      let name = snapshot.link.name
      let result: Result<HomeClient.Report, Error>? = {
        guard includeHome, snapshot.link.sample.active, let name,
          adapter.permitsCurrent(snapshot.key, in: book)
        else { return nil }
        if let home, !home.networks.contains(name) { return .failure(HomeClient.Failure.away) }
        if pairing && ![rules.source, rules.target].contains(name) {
          return .failure(HomeClient.Failure.away)
        }
        return Result { try HomeClient.read(home, expected: name, rules: rules) }
      }()
      DispatchQueue.main.async {
        guard self.travelGeneration == session else {
          self.busy = ""
          if !self.paused { self.sampleNow(scheduled: scheduled, completion: completion) }
          return
        }
        if scheduled { self.linkAtStartup = false }
        if let result, let name, generation == self.homeGeneration, !self.needsAccess, !self.paused
        {
          self.useHome(result, name: name)
        } else if scheduled || name != self.lastHomeNetwork || !snapshot.link.sample.active {
          self.resetHomeReading()
        }
        self.accept(snapshot, scheduled: scheduled)
        completion?(snapshot.link.sample)
      }
    }
  }
  private func accept(_ snapshot: Snapshot, scheduled: Bool, afterSwitch: Outcome? = nil) {
    busy = ""
    cancelNameRead()
    if latest?.accessPoint != snapshot.accessPoint || latest?.channel != snapshot.channel
      || latest?.band != snapshot.band || latest?.link.name != snapshot.link.name
      || !snapshot.link.sample.active
      || (survey.map { Date().timeIntervalSince($0.time) > 300 } ?? false)
    {
      clearSurvey()
    }
    latest = snapshot
    if afterSwitch != nil { resetHomeReading() }
    if snapshot.link.name == nil { refreshMissingName() }
    let s = snapshot.link.sample
    clock = Date()
    securityNotice.update(protection, key: currentKey)
    guard scheduled else {
      if protection?.warning != nil {
        notice = ""
        syncAlert()
        redraw?()
        return
      }
      let local = s.local.map { "\(Int($0.rounded())) ms" } ?? "미확인"
      let remote = s.remote.map { "\(Int($0.rounded())) ms" } ?? "미확인"
      let result = Monitor([s], now: s.time, silentRouter: monitor.routerSilent).advice
      notice = "방금 확인 · \(result.title) · 공유기 \(local) · 인터넷 \(remote)"
      return
    }
    notice = ""
    guard !paused else { return }
    let key = currentKey
    if lastScheduledKey != key {
      sessionStart = s.time
      if sessionTest?.key != key { sessionTest = nil }
      if afterSwitch == nil {
        log.assistance = nil
        if lastScheduledKey?.name == key?.name { storeImpact(tracker.interrupt()) }
      }
      policy = Policy()
      lastHold = nil
      backupPolicy = BackupPolicy()
      reconnectPolicy = ReconnectPolicy()
      lastScheduledKey = key
    }
    let safeToAct = protection?.permitsChange == true
    if safeToAct, let mode = snapshot.security, !probeAgain && snapshot.portal != .intercepted {
      log.places?.learnSecurity(mode, key: key)
    }
    let cleared = portalEnabled && snapshot.portal == .clear
    let intercepted = portalEnabled && snapshot.portal == .intercepted
    let login = portalCheck.observe(
      portalEnabled ? (snapshot.portal ?? .unknown) : .unknown, key: key, at: s.time)
    let loginPending = intercepted || login
    probeAgain = loginPending
    let eligible =
      !loginPending && afterSwitch == nil && snapshot.wired == false && s.time > excludeThrough
    experience.observe(
      s, key: key, load: snapshot.burst, eligible: eligible && !(key.map(places.isTarget) ?? false),
      routerSilent: Monitor(
        sessionRows + [s], now: clock, silentRouter: silentRouters.contains(snapshot.link.name)
      ).routerSilent)
    if let issue = experience.opened, let detail = experience.evidence {
      event(issue.title + " · " + detail)
    }
    let previousSignal = watch.signal?.kind
    watch.observe(
      s, key: key,
      eligible: eligible && !(key.map(places.isTarget) ?? false)
        && experience.finding == nil && snapshot.burst != nil && snapshot.burst?.direction == nil,
      reference: currentPlace?.reference(before: s.time))
    if let signal = watch.signal, signal.kind != previousSignal {
      event("변화 감지 · " + signal.kind.title)
    }
    personalLatency.observe(s, place: currentPlace, eligible: eligible)
    if protection?.warning != .securityChanged && !(currentPlace?.personal == true && !safeToAct) {
      log.places?.record(
        snapshot.link, key: key, portal: loginPending, exclude: personalLatency.exclude,
        restart: personalLatency.change == .persistent, continuous: eligible && coverageKey == key,
        delayed: personalLatency.delayed, opened: personalLatency.change == .opened)
    }
    coverageKey = eligible ? key : nil
    let validReview =
      safeToAct && !loginPending && snapshot.wired == false && s.time > excludeThrough
    let receipt = validReview ? tracker.observe(snapshot.link) : tracker.interrupt()
    storeImpact(receipt)
    switch personalLatency.change {
    case .opened: event("평소보다 느린 응답 3회 연속")
    case .recovered: event("평소 응답 범위로 회복")
    case .persistent: event("30분간 지연 지속 · 평소 응답 기준 다시 확인")
    case nil: break
    }
    evaluateReview(s, key: validReview ? key : nil, receipt: receipt)
    macTrend.observe(
      s, key: key, bytes: loginPending || s.time <= excludeThrough ? nil : snapshot.macBytes)
    if s.time > excludeThrough, let reading = traffic?.latest {
      homeTrend.observe(s, usage: HomeTraffic(reading, previous: scheduledReading).internet)
      scheduledReading = reading
    }
    let wiredPreferred = Priority(log.priority).wiredFirst && snapshot.wired == true
    var assistance = log.assistance ?? Assistance()
    assistance.observe(
      s, tcpReached: snapshot.tcpReached || cleared, afterSwitch: afterSwitch,
      accessBlocked: log.rules.mode == .automatic && needsAccess, wiredPreferred: wiredPreferred,
      wanDisconnected: traffic?.latest.connected == false, portal: login)
    log.assistance = assistance
    if log.samples.last?.health != s.health {
      event(s.health.rawValue)
    }
    log.weekly?.observe(s)
    log.samples = Array((log.samples + [s]).suffix(2880))
    silentRouters.observe(snapshot.link.name, monitor)
    highLatency = LatencyHistory.elevated(log.samples)
    records.prune(log, elevated: highLatency)
    let rules = log.rules
    let defaults = safeToAct && places.usesDefault(key, name: snapshot.link.name)
    if wiredPreferred || !defaults || loginPending { policy = Policy() }
    if case let .result(survey) = comparison,
      survey.current.name != snapshot.link.name
        || (survey.sourceKey != nil && survey.sourceKey != key)
    {
      comparison = .failed("연결이 바뀌었어요. 다시 비교해 주세요.")
    }
    let canEvaluate =
      defaults && !loginPending && afterSwitch == nil && !wiredPreferred && !needsAccess
      && comparison == nil && reconnectRequest == nil
    let evaluationPair =
      qualityEnabled
      ? approvedPair
      : (Priority(log.priority).preferred == .wifi ? QualityPair(rules, book: places) : nil)
    decision = choice.observe(
      s, key: key, pair: evaluationPair, book: places,
      allowed: canEvaluate && eligible && !diskError && snapshot.personal && !showingPlaces
        && !showingHome,
      idleAudio: snapshot.audioIdle, bytes: snapshot.macBytes, lastAction: log.lastAction,
      holdUntil: log.extendedHold(s.time) ?? log.qualityHold)
    if decision == .consider && !qualityEnabled {
      event("품질 비교 · 과거 응답이 더 빠른 후보 있음 (모의 판정)")
    }
    let selected = qualityEnabled && decision == .consider ? approvedPair : nil
    let attempt =
      qualityEnabled
      ? selected != nil
      : canEvaluate && policy.eligible(snapshot.link, rules: rules, lastAction: log.lastAction)
    let retry = reconnectPolicy.eligible(
      snapshot.link, accessPoint: snapshot.accessPoint, grant: log.reconnect,
      blocked: !defaults || cleared || loginPending || afterSwitch != nil || attempt
        || rules.mode == .preview
        || (!qualityEnabled && rules.mode == .automatic && snapshot.link.name == rules.source)
        || snapshot.wired != false || needsAccess || diskError || comparison != nil
        || reconnectRequest != nil,
      routerResponded: traffic != nil, lastAction: log.lastAction,
      requireExtraChecks: log.extraChecksUntil(s.time) != nil)
    let backup = backupPolicy.evaluate(
      snapshot.link, plan: BackupPlan(places, at: key),
      blocked: !safeToAct || !snapshot.personal || cleared || loginPending
        || snapshot.wired != false
        || rules.mode == .preview || afterSwitch != nil || needsAccess || diskError
        || comparison != nil || reconnectRequest != nil,
      lastAction: log.lastAction)
    if attempt || retry || backup != nil { switching = true }
    save()
    if let backup, !diskError {
      runRecovery(backup.rules, oneTime: false, backup: backup)
    } else if attempt && !diskError {
      runRecovery(rules, oneTime: false, quality: selected)
    } else if retry, !diskError, let grant = log.reconnect {
      runReconnect(grant)
    } else {
      switching = false
      if attempt || retry || backup != nil { redraw?() }
      syncAlert()
    }
  }
  func clearSurvey() {
    surveyGeneration += 1
    survey = nil
    surveyError = ""
  }
  func checkChannels() {
    guard !paused, busy.isEmpty, !needsAccess else { return }
    clearSurvey()
    let generation = surveyGeneration
    busy = "채널 점검 중"
    queue.async { [adapter] in
      let before = adapter.currentKey()
      let result = adapter.channelSurvey()
      let after = adapter.currentKey()
      DispatchQueue.main.async {
        self.busy = ""
        guard self.showingHome, self.surveyGeneration == generation, !self.paused, !self.needsAccess
        else { return }
        guard let before, before == after, before == self.currentKey,
          result == nil
            || (result?.channel == self.latest?.channel
              && result?.band.rawValue == self.latest?.band)
        else {
          self.surveyError = "연결이 바뀌었어요. 다음 관측 후 다시 확인하세요."
          return
        }
        self.clock = Date()
        self.survey = result
        if result == nil { self.surveyError = "2.4·5 GHz 연결과 위치 권한을 확인한 뒤 다시 시도하세요." }
      }
    }
  }

  func requestReconnect() {
    guard !paused, busy.isEmpty, !needsAccess, reconnectRequest == nil, let name = ssid else {
      return
    }
    guard protection?.permitsChange == true else {
      reconnectHint = "접속 지점과 보안 방식을 먼저 확인하세요."
      return
    }
    busy = "저장된 Wi-Fi 확인 중"
    reconnectHint = ""
    queue.async { [adapter] in
      let grant = adapter.grantForCurrent()
      DispatchQueue.main.async {
        self.busy = ""
        guard self.page == 2 else { return }
        guard !self.paused, !self.needsAccess, let grant, grant.name == name, self.ssid == name
        else {
          self.reconnectHint = "저장된 WPA2·3 개인용 Wi-Fi와 신호, 유선 연결 여부를 확인하세요."
          return
        }
        self.reconnectRequest = grant
      }
    }
  }
  func setReconnect(_ grant: ReconnectGrant?) {
    guard !switching else { return }
    if let grant,
      needsAccess || paused || protection?.permitsChange != true || ssid != grant.name
        || latest?.accessPoint != grant.id
    {
      reconnectHint = "연결이 바뀌었어요. 다음 관측 후 다시 시도하세요."
      return
    }
    var next = log
    next.reconnect = grant
    do {
      try Disk.save(next)
      log = next
      diskError = false
      reconnectHint = ""
      reconnectPolicy = ReconnectPolicy()
    } catch {
      diskError = true
      reconnectHint = "저장하지 못했어요. 저장 공간을 확인하고 다시 시도하세요."
    }
  }
  private func runReconnect(_ grant: ReconnectGrant) {
    cancelNameRead()
    busy = "재연결 조건 확인 중"
    let journal = log
    let generation = homeGeneration
    let adapter = MacAdapter(profiles: places, expectedSource: grant)
    queue.async { [adapter] in
      var updated = journal
      var started: Date?
      let outcome = Reconnect.run(
        grant, adapter: adapter,
        reserve: {
          guard
            DispatchQueue.main.sync(execute: {
              self.homeGeneration == generation && self.switching && !self.needsAccess
                && self.log.reconnect == grant && !self.paused && !self.diskError
            })
          else { return false }
          updated.lastAction = Date()
          do {
            try Disk.save(updated)
            return true
          } catch {
            updated.lastAction = journal.lastAction
            return false
          }
        },
        started: {
          started = Date()
          DispatchQueue.main.async {
            self.reconnecting = true
            self.repairing = true
            self.busy = "같은 Wi-Fi 재연결 확인 중"
            self.redraw?()
          }
        })
      let refreshed = adapter.measure(confirmOutage: true)
      let stamp = updated.lastAction
      let joined = started
      DispatchQueue.main.async {
        self.switching = false
        self.repairing = false
        self.reconnecting = false
        self.log.lastAction = stamp
        self.policy = Policy()
        if let joined {
          let receipt = self.tracker.reconnected(at: joined, grant: grant, outcome: outcome)
          self.beginReview(receipt, target: grant)
          self.event(
            outcome == .changed
              ? "같은 Wi-Fi 재연결 · 응답 확인"
              : outcome == .failed ? "같은 Wi-Fi 재연결 · 응답 미확인" : "다른 망으로 바뀌어 재연결 확인 중단")
        } else {
          self.event("재연결 보류 · 연결과 전송 상태 재확인")
        }
        self.accept(refreshed, scheduled: true, afterSwitch: joined == nil ? .unavailable : outcome)
      }
    }
  }
  private func syncAlert() {
    guard !switching, let remedy, let id = alertEpisode else {
      Alerts.shared.clear()
      return
    }
    Alerts.shared.present(remedy, episode: id)
  }
  private func runRecovery(
    _ rules: Rules, oneTime: Bool, backup: BackupPlan? = nil, selection: SignalComparison? = nil,
    quality: QualityPair? = nil
  ) {
    let generation = homeGeneration
    // A confirmed manual switch, backup and quality switching use separate checks.
    let ordinary = !oneTime && backup == nil && quality == nil
    let adapter = MacAdapter(
      minimumGain: oneTime ? SignalComparison.minimumGain : nil, backup: backup,
      checkPortals: portalEnabled, selection: selection, qualityPair: quality, profiles: places,
      expectedSource: currentKey, protectsActivity: ordinary,
      sourceOnline: latest.map {
        $0.link.sample.reachable || $0.tcpReached || $0.portal == .clear
      } ?? true)
    cancelNameRead()
    switching = true
    busy = backup != nil ? "비상 연결 확인 중" : rules.mode == .automatic ? "전환 조건 확인 중" : "모의 실행 중"
    let journal = log
    queue.async { [adapter] in
      var updated = journal
      let result = Recovery.run(
        rules, adapter: adapter,
        willJoin: {
          DispatchQueue.main.async {
            self.joinedAt = Date()
            self.repairing = true
            self.busy = oneTime ? "Wi-Fi 전환 및 연결 확인 중" : "자동 개선 중 · 연결 전환 및 검증"
            self.redraw?()
          }
        },
        release: { updated.lastAction = journal.lastAction }
      ) {
        guard
          DispatchQueue.main.sync(execute: {
            self.switching && !self.needsAccess && self.homeGeneration == generation && !self.paused
              && !self.diskError
              && (quality == nil
                || (quality == self.approvedPair && self.currentKey == quality?.source
                  && self.comparison == nil && !self.showingPlaces && !self.showingHome))
              && (backup == nil || BackupPlan(self.places, at: self.currentKey) == backup)
          })
        else { return false }
        updated.lastAction = Date()
        if quality != nil { updated.qualityHold = Date().addingTimeInterval(86400) }
        do {
          try Disk.save(updated)
          return true
        } catch {
          updated.lastAction = journal.lastAction
          return false
        }
      }
      let stamp = updated.lastAction
      let held = updated.qualityHold
      // Refresh after the attempt, before leaving the yellow animation.
      let refreshed =
        stamp == journal.lastAction && backup == nil ? nil : adapter.measure(confirmOutage: true)
      DispatchQueue.main.async {
        // A late hold stops before the change, so there is no attempt to review.
        if let time = self.joinedAt, result.hold == nil {
          let receipt = self.tracker.switched(
            at: time, rules: rules, outcome: result, manual: oneTime, backup: backup != nil)
          let destination = refreshed?.key.flatMap { $0.name == rules.target ? $0 : nil }
          self.beginReview(
            receipt, target: quality?.target ?? backup?.target ?? destination,
            quality: quality != nil)
        }
        self.joinedAt = nil
        self.repairing = false
        self.switching = false
        if ordinary {
          self.lastHold = result.hold
          if let hold = result.hold {
            if self.log.holds == nil { self.log.holds = HoldHistory() }
            self.log.holds?.record(hold, at: Date())
          }
        }
        self.log.lastAction = stamp
        if quality != nil && stamp != journal.lastAction { self.log.qualityHold = held }
        if let refreshed {
          self.policy = Policy()
          self.accept(refreshed, scheduled: true, afterSwitch: result)
        } else {
          self.syncAlert()
        }
        let message =
          backup != nil
          ? "비상 연결 · "
            + (result == .changed
              ? "등록한 보조망에 연결했어요. 모바일 데이터 사용에 주의하세요."
              : result == .unavailable ? "보조망이나 전환 조건을 확인할 수 없어 보류했어요." : result.rawValue)
          : quality != nil
            ? "품질 전환 · " + result.rawValue
            : oneTime && result == .unavailable
              ? "현재 연결이나 신호가 달라져 전환하지 않았어요. 다시 비교해 주세요."
              : (oneTime ? "이번만 전환 · " : "") + result.rawValue
        self.notice = oneTime ? message : ""
        if self.log.events.first?.message != message { self.event(message) }
        self.busy = ""
        self.save()
      }
    }
  }
  func testSpeed() {
    guard busy.isEmpty, !paused else { return }
    watch = EarlyWatch()
    stopReview()
    storeImpact(tracker.interrupt())
    busy = "속도 측정 중 · 약 12초"
    notice = ""
    let expected = currentKey
    let generation = travelGeneration
    queue.async { [adapter] in
      let speed = adapter.speed(expected: expected)
      DispatchQueue.main.async {
        self.busy = ""
        self.clock = Date()
        self.excludeThrough = self.clock.addingTimeInterval(30)
        self.experience = Experience()
        self.macTrend = MacTrafficTrend()
        self.homeTrend = HomeTrend()
        self.scheduledReading = nil
        guard !self.paused, self.travelGeneration == generation, self.currentKey == expected else {
          self.notice = "연결이나 설정이 바뀌어 측정값을 저장하지 않았어요."
          return
        }
        if let speed {
          self.sessionTest = (expected, speed)
          self.log.speed = speed
          if self.protection?.warning == nil { self.log.places?.recordTest(speed, key: expected) }
          let detail = self.speedReport?.headline.map { " · " + $0 } ?? ""
          self.event("속도 측정  ↓ \(Int(speed.down))  ↑ \(Int(speed.up)) Mbps" + detail)
          self.save()
        } else {
          self.notice = "속도 측정 실패 · Wi-Fi 연결을 확인해 주세요"
          self.save()
        }
      }
    }
  }
}
