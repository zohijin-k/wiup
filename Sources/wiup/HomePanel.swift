import SwiftUI
import WiupCore

struct HomePanel: View {
  @ObservedObject var model: Model
  private var linked: Bool { model.log.home != nil }
  private var unavailable: Bool { !model.busy.isEmpty || model.paused }
  private var refreshing: Bool { model.busy == "집 공유기 확인 중" }
  private var missingName: Bool { model.ssid == nil && !model.paused }
  private var help: String {
    if model.paused { return "관측을 재개하면 집 공유기도 다시 확인해요." }
    if missingName { return "이 집 Wi-Fi에 연결했는지 확인하려면 Wi-Fi 이름을 읽을 수 있어야 해요." }
    switch model.homeIssue {
    case .away: return "등록한 집 Wi-Fi에 돌아오면 자동으로 다시 확인해요."
    case .noRoute: return "이 Mac이 집 Wi-Fi를 통해 인터넷에 연결돼 있는지 확인하세요."
    case .wrongDevice: return "다른 공유기가 응답해서 조회를 멈췄어요. 공유기를 교체했다면 연동을 해제하고 다시 연결하세요."
    case .notAvailable:
      return "공유기 상태를 읽지 못했어요. 지원하는 ipTIME 공유기와 Mac의 로컬 네트워크 권한이 필요해요. 기존 Wi-Fi 관측은 계속돼요."
    case nil:
      if linked { return "다음 자동 관측에서 집 공유기를 확인할게요." }
      return "집 전체의 인터넷 사용량과 이 Mac의 Wi-Fi 사용량을 비교해요. 공유기 암호나 기기별 사용 기록은 수집하지 않아요."
    }
  }
  private func value(_ rate: Double?) -> String {
    guard let rate else { return "—" }
    if rate > 0 && rate < 0.1 { return "<0.1" }
    return String(format: "%.1f", rate)
  }
  private func row(_ name: String, _ usage: Usage?, main: Bool = false) -> some View {
    HStack {
      Text(name).fontWeight(.semibold)
      Spacer()
      Text(value(usage?.down)).frame(width: 108, alignment: .trailing)
      Text(value(usage?.up)).frame(width: 108, alignment: .trailing)
    }.font(.system(size: main ? 18 : 15, weight: .medium)).monospacedDigit()
      .foregroundStyle(main ? Color.bright : Color.muted)
  }
  private func details(_ traffic: HomeTraffic) -> some View {
    let state = traffic.latest.connected
    return VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text(state == true ? "인터넷 연결됨" : state == false ? "인터넷 연결 끊김" : "연결 확인 중")
          .font(.system(size: 17, weight: .bold))
        Spacer()
        Text(traffic.latest.time.formatted(date: .omitted, time: .standard) + " 기준")
          .foregroundStyle(Color.detail)
      }
      VStack(spacing: 12) {
        HStack {
          Text(
            traffic.internet == nil
              ? "사용량 · Mbps" : "최근 \(Int(traffic.seconds.rounded()))초 평균 · Mbps")
          Spacer()
          Label("받기", systemImage: "arrow.down").frame(width: 108, alignment: .trailing)
          Label("보내기", systemImage: "arrow.up").frame(width: 108, alignment: .trailing)
        }.font(.system(size: 12)).foregroundStyle(Color.detail)
        row("집 전체", traffic.internet, main: true)
        Divider()
        row("이 Mac", traffic.mac)
      }.padding(16).background(Color.page, in: RoundedRectangle(cornerRadius: 14))
      Text(
        state == false
          ? Remedy.wan.instruction
          : traffic.latest.total == nil
            ? "지금은 공유기 사용량을 확인할 수 없어요. 다음 관측 때 다시 확인할게요."
            : traffic.internet == nil
              ? "다음 관측부터 평균 사용량이 표시돼요. 약 30초 걸려요."
              : model.homeTrend.hint?.guidance
                ?? "현재 쓰고 있는 양이에요. 이 Mac에는 집 안에서 주고받은 파일도 포함돼 집 전체보다 클 수 있어요."
      )
      .foregroundStyle(Color.muted).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
    }
  }
  private var channelGuidance: String? {
    guard let diagnosis = model.slowdown, case .channel = diagnosis else { return nil }
    return diagnosis.guidance
  }
  @ViewBuilder private var surveyResult: some View {
    if let result = model.survey {
      VStack(alignment: .leading, spacing: 5) {
        Text("\(result.band.rawValue) · 채널 \(result.channel) · 겹치는 신호 약 \(result.nearby)개")
          .fontWeight(.semibold)
        Text(
          channelGuidance ?? result.alternative.map {
            "채널 \($0) 쪽이 덜 겹쳐 보여요. 공유기의 자동 채널 선택이 켜져 있는지 확인하세요."
          }
            ?? "주변 신호만으로는 채널 변경을 권할 근거가 부족해요."
        )
        .foregroundStyle(Color.muted).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
      }
    } else if !model.surveyError.isEmpty {
      Text(model.surveyError).foregroundStyle(Color.muted).fixedSize(
        horizontal: false, vertical: true)
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 17) {
      HStack(spacing: 9) {
        Image(systemName: "wifi.router").foregroundStyle(Color.radio).font(.system(size: 18))
        Text("집 공유기").font(.system(size: 20, weight: .bold))
        if let home = model.log.home {
          Text(home.model).foregroundStyle(Color.detail).lineLimit(1)
        }
        Spacer()
        Button {
          model.showingHome = false
        } label: {
          Image(systemName: "xmark").font(.system(size: 12, weight: .bold))
            .frame(width: 26, height: 26).background(Color.group, in: Circle())
        }.keyboardShortcut(.cancelAction).accessibilityLabel("닫기")
      }
      if let traffic = model.traffic, !missingName && !model.paused {
        details(traffic)
      } else {
        Text(help).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
        if !linked {
          Text("연결하면 공유기 식별값과 Wi-Fi 이름을 이 Mac에 저장해요. 공유기 설정은 그대로 유지돼요.")
            .foregroundStyle(Color.detail).fixedSize(horizontal: false, vertical: true)
        }
      }
      if !model.paused && !missingName { surveyResult }
      HStack {
        if linked {
          Button("연동 해제") { model.unlinkHome() }.foregroundStyle(Color.detail).disabled(
            !model.busy.isEmpty)
        }
        Spacer()
        if !model.paused && !missingName {
          Button(model.busy == "채널 점검 중" ? "점검 중…" : "채널 점검") { model.checkChannels() }
            .glassAction().disabled(unavailable).help("주변 신호가 얼마나 겹치는지 추정해요. 공유기 설정은 바꾸지 않아요.")
        }
        if model.paused {
          Button("관측 재개") { model.togglePause() }.glassAction()
        } else if missingName {
          Button(model.access) { model.giveAccess() }.glassAction()
        } else if linked {
          Button {
            model.linkOrRefreshHome()
          } label: {
            ZStack {
              if refreshing {
                ProgressView().controlSize(.small)
              } else {
                Image(systemName: "arrow.clockwise").font(.system(size: 14, weight: .semibold))
              }
            }
            .frame(width: 32, height: 32)
            .background(Color.group, in: Circle()).contentShape(Circle())
          }
          .buttonStyle(GlassTool()).disabled(unavailable)
          .accessibilityLabel(refreshing ? "집 공유기 확인 중" : "집 공유기 새로고침")
          .help("집 공유기 새로고침")
        } else {
          Button(refreshing ? "확인 중…" : "집 공유기 연결") {
            model.linkOrRefreshHome()
          }.glassAction(primary: true).disabled(unavailable)
        }
      }
    }.padding(22).frame(width: 470).background(Color.sheet).foregroundStyle(Color.bright)
      .font(.system(size: 13, weight: .medium)).buttonStyle(.plain)
      .onDisappear { model.clearSurvey() }
  }
}
