import AppKit
import SwiftUI
import WiupCore

struct Panel: View {
  @ObservedObject var model: Model
  static let defaultSize = CGSize(width: 840, height: 648)
  private var active: Bool { model.busy.isEmpty && !model.paused }
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  private var signalGlow: Bool {
    colorScheme == .dark && contrast == .standard && !reduceTransparency && m.signalArcs > 0
  }
  @State private var guide = false
  @State private var managementAnchor: String?
  @State private var monitorAnchor: String?
  private var m: Monitor { model.monitor }
  private var subtitle: String {
    if model.diskError { return "저장 실패 · 자동 전환 중지" }
    if !model.busy.isEmpty { return model.busy }
    if model.paused { return "관측 일시 정지" }
    if let last = m.recent.last {
      return last.time.formatted(date: .omitted, time: .standard) + " 업데이트"
    }
    return "최근 자동 관측 없음"
  }
  private let pages = ["모니터", "관측 기록", "자동 관리"]
  var body: some View {
    GeometryReader { proxy in
      let compact = proxy.size.width < 820
      let inset: CGFloat = compact ? 16 : 24
      let available = proxy.size.height - 88 - inset
      VStack(spacing: 0) {
        toolbar
        if model.page == 0 {
          ScrollView {
            monitor(compact: compact, height: available)
          }.scrollPosition(id: $monitorAnchor, anchor: .top).scrollBounceBehavior(.basedOnSize)
        } else {
          HStack(spacing: 8) {
            Text(pages[model.page]).font(.system(size: 24, weight: .bold))
            Spacer()
            Circle().fill(Color(nsColor: WiupSymbol.dotColor(model.indicator))).frame(
              width: 8, height: 8)
            Text(model.indicatorText).fontWeight(.semibold)
            Text(subtitle).foregroundStyle(Color.detail).monospacedDigit()
          }.font(.system(size: 12)).frame(minHeight: 68)
          if model.page == 1 {
            Records(model: model, state: model.records, compact: compact)
          } else {
            ScrollView {
              Management(model: model, compact: compact)
                .frame(minHeight: max(460, available - 68), alignment: .top)
            }.scrollPosition(id: $managementAnchor, anchor: .top).scrollBounceBehavior(.basedOnSize)
          }
        }
      }
      .padding(.horizontal, inset).padding(.bottom, inset).padding(.top, 40)
      .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
    }
    .background(Color.page).foregroundStyle(
      Color.bright
    )
    .font(.system(size: 13, weight: .medium)).buttonStyle(.plain)
    .sheet(
      isPresented: Binding(
        get: { model.comparison != nil }, set: { if !$0 { model.comparison = nil } })
    ) {
      Comparison(model: model).preferredColorScheme(colorScheme)
    }.sheet(isPresented: $model.showingHome) {
      HomePanel(model: model).preferredColorScheme(colorScheme)
    }.sheet(isPresented: $model.showingPlaces) {
      PlacesPanel(model: model).preferredColorScheme(colorScheme)
    }.sheet(isPresented: $model.showingSecurity) {
      SecurityDetails(model: model).preferredColorScheme(colorScheme)
    }
  }
  private var toolbar: some View {
    ZStack {
      HStack {
        HStack(spacing: 6) {
          LiveMark(motion: model.motion, inset: 0).frame(width: 24, height: 24)
          Wordmark().frame(width: 55, height: 24).accessibilityHidden(true)
        }.padding(.leading, -2)
        Spacer()
        HStack(spacing: 0) {
          tool(model.paused ? "play.fill" : "pause.fill", model.paused ? "관측 재개" : "전체 일시정지") {
            model.togglePause()
          }.disabled(!model.busy.isEmpty)
          tool("arrow.clockwise", "지금 확인 · 자동 관측과 별도") {
            monitorAnchor = "status"
            model.page = 0
            model.sampleNow()
          }.disabled(!active)
          tool("questionmark", "상태 안내") { guide.toggle() }
            .popover(isPresented: $guide) { guideContents.preferredColorScheme(colorScheme) }
        }
      }
      GlassPicker(
        options: Array(pages.indices),
        selection: $model.page, name: { pages[$0] }
      )
      .frame(width: 282)
    }.frame(minHeight: 40)
  }

  private func tool(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
        .frame(width: 48, height: 48).contentShape(Circle())
    }.buttonStyle(GlassTool()).accessibilityLabel(title).help(title)
  }

  private var guideContents: some View {
    VStack(alignment: .leading, spacing: 12) {
      MotionDemo()
      HStack(spacing: 12) {
        ForEach(Indicator.allCases, id: \.self) { state in
          VStack {
            Image(
              nsImage: WiupSymbol.image(
                state, ink: colorScheme == .dark ? .white : .black, size: 32))
            Text(state.rawValue).font(.caption)
          }
        }
      }
      Text(
        "빨간 점이 보이면 메뉴를 열어 원인과 다음 행동을 확인하세요. 노란 점은 연결 복구와 검증 중에만 움직여요. 빈 원은 관측 중지 또는 측정 대기예요."
      )
      Divider()
      Text("신호가 연속으로 약해지거나 평소보다 응답 시간이 늘면 추세를 먼저 표시해요. 이때는 알리거나 연결을 바꾸지 않아요.")
      Text("채널 옆 방패를 눌러 보안 판단 근거를 확인하세요. 초록 점은 연결 상태를 뜻하며 보안을 보증하지 않아요.")
      Text("측정값 읽기").font(.headline)
      Text("U 위의 파란 곡선은 Wi-Fi 신호가 강할수록 늘어나요. 신호가 약해도 응답이 정상이면 초록 점을 유지해요.")
      Text("그래프는 최근 15분을 표시해요. 무선 신호는 높을수록, 응답 시간은 낮을수록 좋아요. 점은 신호 최저값과 응답 최댓값이에요. 빈 구간은 측정값이 없어요.")
      ForEach(Zone.allCases, id: \.self) { z in Text(z.rawValue + "     " + z.target) }
      Text("세 번 연속 응답이 없거나 복구에 실패하면 빨간 점이 떠요. 로그인이 필요한 Wi-Fi도 두 번 확인한 후 알려줘요.")
      Text("외부 두 곳에서 응답이 없어도 TCP 연결이 되면 알리지 않아요.")
    }.frame(width: 328).padding(20).foregroundStyle(.primary)
  }
  private func grade(_ zone: Zone) -> (String, Color) {
    switch m.lamp(zone) {
    case .unknown: return (zone == .router && m.routerSilent ? "응답 없음" : "미확인", .detail)
    case .failure: return ("실패", .warning)
    case .caution: return (zone == .wifi ? "약함" : "지연", .warning)
    case .good:
      if let signal = model.earlySignal, zone == (signal.kind == .signal ? .wifi : .internet) {
        return (zone == .wifi ? "약해지는 중" : "늘어나는 중", .radio)
      }
      if zone == .internet && model.experienceFinding != nil { return ("불규칙", .radio) }
      if zone == .internet && model.personalTitle != nil {
        return (model.confirmingRecovery ? "회복 확인 중" : "평소보다 느림", .radio)
      }
      if zone == .wifi && m.signalArcs == 1 { return ("약함", .warning) }
      return ("좋음", .detail)
    }
  }

  private var setupRecommended: Bool {
    model.places.items.isEmpty && !model.paused && !model.repairing && model.remedy == nil
      && (m.advice == .stable || m.advice == .weakButResponsive) && model.suggestion != nil
  }
  private var compareRecommended: Bool {
    !model.paused && !model.repairing && m.advice == .unstable
  }

  private var connection: some View {
    HStack(spacing: 8) {
      Image(systemName: "wifi").accessibilityHidden(true)
      if let name = model.ssid {
        Text(model.currentPlace?.label ?? name).lineLimit(1).truncationMode(.middle).help(name)
        Text("·")
      }
      Text(model.latest?.band ?? "Wi-Fi").fixedSize()
      if let channel = model.latest?.channel, channel > 0 {
        Text("· 채널 \(channel)").fixedSize()
      }
      if let check = model.protection {
        Button {
          model.showingSecurity = true
        } label: {
          HStack(spacing: 4) {
            Image(systemName: check.warning != nil ? "exclamationmark.shield" : "shield")
            Text(check.caption)
            Image(systemName: "chevron.right").font(.caption2.bold())
          }.fixedSize().contentShape(Rectangle())
        }.foregroundStyle(check.warning != nil ? Color.warning : Color.radio)
          .accessibilityLabel("Wi-Fi 보안 · " + check.caption)
          .accessibilityHint("판단 근거와 권장 행동을 확인합니다.")
          .help("Wi-Fi 보안 판단 근거 보기").disabled(!model.canShowSecurity)
      }
      if model.ssid == nil && !model.paused {
        if model.readingName || (model.latest == nil && !model.busy.isEmpty) {
          Text("이름 확인 중…").padding(.leading, 6)
        } else {
          Button(model.access) { model.giveAccess() }
            .foregroundStyle(Color.radio).padding(.leading, 6).disabled(!active)
            .accessibilityHint(
              model.needsAccess ? "Wi-Fi 이름 확인에 필요한 위치 권한을 요청해요." : "현재 Wi-Fi 이름을 다시 읽어요.")
        }
      }
    }.font(.callout).foregroundStyle(Color.detail)
  }

  private var resultLabel: String {
    let summary = ImpactSummary(model.log.impacts ?? [], now: model.clock)
    if summary.pending > 0 { return "개선 유지 확인 중" }
    if summary.attempts == 0 { return "관리 결과" }
    return "관리 결과 · " + String(summary.attempts) + "건"
  }
  private var tools: some View {
    Menu {
      Button {
        model.compareSignals()
      } label: {
        Label("Wi-Fi 비교", systemImage: "arrow.left.arrow.right")
      }.disabled(!active)
      Button {
        model.showingPlaces = true
      } label: {
        Label("내 Wi-Fi", systemImage: "mappin.and.ellipse")
      }
      Button {
        model.showingHome = true
      } label: {
        Label("집 공유기", systemImage: "wifi.router")
      }
    } label: {
      HStack(spacing: 8) {
        Text("연결 도구").fontWeight(.semibold)
        Image(systemName: "chevron.down").font(.caption.bold())
      }.padding(.horizontal, 16).frame(minHeight: 48).contentShape(Capsule())
        .overlay(Capsule().strokeBorder(Color.tabEdge))
    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
      .help("Wi-Fi 비교, 내 Wi-Fi 설정, 집 공유기")
  }
  private func hero(compact: Bool) -> some View {
    HStack(spacing: 16) {
      VStack(alignment: .leading, spacing: 8) {
        connection
        Text(model.indicatorText).font(.largeTitle.bold())
          .accessibilityAddTraits(.isHeader)
        Text(
          !model.paused && !model.repairing && model.remedy == nil
            && !(model.currentKey.map(model.places.isTarget) ?? false)
            && m.advice == .weakButResponsive && model.personalTitle == nil
            && model.experienceFinding == nil && model.earlySignal == nil
            && model.securityStatus == nil
            ? "신호는 약해도 응답 시간은 정상이에요. 지금은 그대로 써도 돼요." : model.nextStep
        )
        .font(.body).foregroundStyle(Color.muted)
        .fixedSize(horizontal: false, vertical: true)
        if !model.notice.isEmpty && !model.paused && !model.repairing
          && model.remedy?.isSecurity != true
        {
          Text(model.notice).font(.callout).foregroundStyle(Color.detail)
            .fixedSize(horizontal: false, vertical: true)
        }
        HStack(spacing: 8) {
          if model.paused {
            Button("관측 재개") { model.togglePause() }.glassAction(primary: true)
              .disabled(!model.busy.isEmpty)
          } else if model.repairing {
            ProgressView().controlSize(.small)
            Text("연결 확인 중").foregroundStyle(Color.detail)
          } else if let remedy = model.remedy {
            Button(remedy.destination.label) { model.resolve(remedy.destination) }
              .glassAction(primary: true).disabled(!active)
            if model.openLoginAvailable {
              Button("공식망 확인 후 로그인") { model.resolve(.login) }.glassAction().disabled(!active)
                .help("직원에게 공식 Wi-Fi 이름을 확인한 경우에만 로그인 화면을 여세요.")
            }
          } else {
            if model.offerSurvey {
              Button("채널 점검") {
                model.showingHome = true
                model.checkChannels()
              }.glassAction(primary: true).disabled(!active)
            } else if compareRecommended || model.experienceFinding == .gaps {
              Button("Wi-Fi 비교") { model.compareSignals() }.glassAction(primary: true).disabled(
                !active)
            } else if setupRecommended {
              Button("내 Wi-Fi 설정") { model.showingPlaces = true }.glassAction(primary: true)
            }
            tools
            Button {
              model.showEvents()
            } label: {
              HStack(spacing: 8) {
                Image(systemName: "clock.arrow.circlepath")
                Text(resultLabel).fontWeight(.semibold)
                Image(systemName: "chevron.right").font(.caption.bold())
              }.padding(.horizontal, 8).frame(minHeight: 48).contentShape(Rectangle())
            }.foregroundStyle(Color.radio).help("최근 7일의 자동 조치와 5분 뒤 결과 보기")
          }
        }
      }
      Spacer(minLength: 0)
      SignalMark(motion: model.motion, level: m.signalArcs, glow: signalGlow)
        .padding(.trailing, compact ? 8 : 24).accessibilityHidden(true)
    }.padding(.top, 16).frame(minHeight: 164)
  }

  private func monitor(compact: Bool, height: CGFloat) -> some View {
    let graphHeight = max(202, height - 334)
    return VStack(spacing: 0) {
      hero(compact: compact).id("status")
      HStack {
        Text("최근 15분").font(.system(size: 15, weight: .bold))
        Spacer()
        Text((active ? "30초 간격 · " : "") + subtitle)
          .font(.system(size: 12)).foregroundStyle(Color.detail).monospacedDigit()
      }.frame(minHeight: 48).id("recent")
      VStack(spacing: 0) {
        HStack(spacing: compact ? 16 : 24) {
          ForEach(Zone.allCases, id: \.self) { zone in
            column(zone, plotHeight: graphHeight - 135)
          }
        }.frame(minHeight: graphHeight)
        Divider()
        QualityStrip(
          sample: m.recent.last, experience: model.recentExperience, report: model.speedReport)
      }.padding(.horizontal, compact ? 16 : 24).paper().id("graphs")
      HStack(spacing: compact ? 8 : 16) {
        if let report = model.speedReport {
          SpeedSummary(report: report, experience: model.recentExperience)
        } else {
          VStack(alignment: .leading, spacing: 4) {
            Text("인터넷 속도").font(.system(size: 14, weight: .semibold))
            Text("약 12초 · 데이터 사용량 많음").font(.system(size: 12)).foregroundStyle(Color.detail)
          }
        }
        Spacer()
        transfer(model.sessionSpeed?.down, "받기")
        transfer(model.sessionSpeed?.up, "보내기")
        Text("Mbps").font(.system(size: 12)).foregroundStyle(Color.detail)
        Button(
          model.busy.hasPrefix("속도 측정") ? "측정 중…" : model.sessionSpeed == nil ? "속도 측정" : "속도 다시 측정"
        ) { model.testSpeed() }
        .glassAction(
          primary: model.indicator != .degraded && !model.paused && !model.repairing
            && !compareRecommended && !setupRecommended && !model.offerSurvey
        ).disabled(!active).help("약 12초 동안 많은 데이터를 사용해요.")
      }.frame(minHeight: 72).padding(.top, 8).id("speed")
    }.scrollTargetLayout()
  }
  private func transfer(_ speed: Double?, _ label: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      Label(label, systemImage: label == "받기" ? "arrow.down" : "arrow.up").font(.callout)
        .foregroundStyle(Color.detail)
      Text(speed.map { String(format: "%.1f", $0) } ?? "–").font(
        .system(size: 20, weight: .semibold))
    }.accessibilityElement(children: .combine)
  }
  private func column(_ z: Zone, plotHeight: CGFloat) -> some View {
    let trend = Trend(zone: z, samples: model.sessionRows, now: model.clock)
    let label = z == .wifi ? "무선 신호" : z.rawValue + " 응답"
    let (rating, tone) = grade(z)
    return VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 6) {
        Text(label).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.muted)
        Spacer()
        Text(rating).font(.system(size: 12, weight: .semibold)).foregroundStyle(tone)
      }.frame(minHeight: 18)
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        Text(number(m.recent.last.flatMap(z.value))).font(.system(size: 32, weight: .semibold))
          .monospacedDigit()
        Text(z.unit).font(.system(size: 12)).foregroundStyle(Color.detail)
      }.frame(minHeight: 44)
      TrendLine(trend: trend, color: z == .wifi ? .radio : .trace, glow: z == .wifi && signalGlow)
        .frame(height: plotHeight)
        .padding(
          .top, 6)
      HStack(spacing: 17) {
        Text("평균 ") + Text(number(trend.average)).bold().foregroundColor(.bright)
        Text(z == .wifi ? "최저 " : "최대 ")
          + Text(number(trend.extreme?.value)).bold().foregroundColor(.bright)
      }.font(.system(size: 12)).foregroundStyle(Color.detail).monospacedDigit().frame(height: 18)
        .padding(.top, 8)
    }.frame(maxWidth: .infinity)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("\(label), \(rating)")
      .accessibilityValue(
        "\(number(m.recent.last.flatMap(z.value))) \(z.unit), 15분 평균 \(number(trend.average)), \(z == .wifi ? "최저" : "최대") \(number(trend.extreme?.value))"
      )
  }
}
func number(_ d: Double?) -> String { d.map { String(Int($0.rounded())) } ?? "–" }
