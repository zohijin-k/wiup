import AppKit
import SwiftUI
import WiupCore

struct Management: View {
  @ObservedObject var model: Model
  let compact: Bool
  @ObservedObject private var alerts = Alerts.shared
  @State private var privacy = false
  @State private var confirm = false
  private var observing: Bool { model.draftMode == .monitor }
  private var dirty: Bool { model.hasDraftChanges }
  private var requestAccess: Bool {
    !observing && model.needsAccess && !(model.requiresRenewal && model.draftPair == nil)
      && (!dirty || model.draftMode == .automatic)
  }
  private var explanation: String {
    switch model.draftMode {
    case .monitor: return "연결 품질을 기록해요. 전환 조건을 미리 보려면 모의 실행을 선택하세요."
    case .preview: return "현재 연결을 유지하면서 전환 조건이 맞는 순간을 기록해요."
    case .automatic:
      if model.wantsQuality, !dirty, let end = model.log.extendedHold(model.clock) {
        return "최근 두 번 개선이 이어지지 않아 " + end.formatted(date: .abbreviated, time: .shortened)
          + "까지 품질 전환을 보류해요."
      }
      return model.wantsQuality
        ? "신호가 약하고 공유기 지연이 3회 이어질 때, 더 나은 망으로만 전환을 시도해요."
        : "보조 Wi-Fi를 3회 연속 확인하면 현재 연결이 정상이어도 우선 Wi-Fi로 전환을 시도해요."
    }
  }
  private var hint: String {
    let rule = model.draft
    if model.configurationFailed { return "저장하지 못했어요. 저장 공간을 확인하고 다시 시도하세요." }
    if model.diskError { return "기록을 저장하지 못했어요. 저장 공간을 확인해 주세요." }
    if requestAccess {
      return !dirty && rule.valid
        ? "두 이름은 저장돼 있어요. 현재 연결을 읽으려면 위치 접근을 허용하세요."
        : "현재 Wi-Fi를 확인하려면 위치 접근을 허용해 주세요."
    }
    if model.hasPlaceRule && !dirty && !model.requiresRenewal { return "‘내 Wi-Fi’의 장소별 설정이 우선이에요." }
    if observing {
      if model.log.reconnect != nil && model.log.rules.mode == .monitor {
        return "허용한 Wi-Fi에서만 자동 복구를 시도해요."
      }
      return model.log.rules.mode == .monitor
        ? "Wi-Fi 연결은 그대로 유지돼요." : "관측만 저장하면 전환할 Wi-Fi 이름이 지워져요."
    }
    if !Rules.validName(rule.target) { return "먼저 평소에 쓰고 싶은 우선 Wi-Fi를 골라 주세요." }
    if !Rules.validName(rule.source) { return "전환을 시작할 보조 Wi-Fi를 골라 주세요." }
    if rule.target == rule.source { return "서로 다른 Wi-Fi 두 개를 선택해 주세요." }
    if model.wantsQuality {
      if model.priority.preferred != .wifi { return "핫스팟은 품질 전환 대상으로 쓸 수 없어요. Wi-Fi를 우선으로 올려 주세요." }
      if model.draftPair == nil {
        if let name = [rule.source, rule.target].first(where: { name in
          !model.places.items.contains(where: { $0.key.name == name })
        }) {
          return "‘" + name + "’에 연결한 뒤 ‘내 Wi-Fi’에 등록하세요."
        }
        return "두 보호망을 한 곳씩 등록하고 기본 설정을 선택하세요."
      }
      if model.requiresRenewal && !model.needsAccess {
        return "등록한 접속 지점이 바뀌었어요. 두 곳을 확인한 뒤 다시 저장하세요."
      }
      if !dirty, model.log.extendedHold(model.clock) == nil, let hold = model.log.qualityHold,
        hold > model.clock
      {
        return "전환 효과 확인 중이거나 개선이 불확실해 " + hold.formatted(date: .abbreviated, time: .shortened)
          + "까지 재시도를 보류해요."
      }
      if !dirty, model.decision == .protect { return "오디오나 전송 상태가 불확실해서 연결을 유지해요." }
      if !dirty, model.decision == .insufficient { return "우선 Wi-Fi가 더 나은지 확인할 기록이 부족해요." }
    }
    if model.paused { return "관측을 재개하면 조건을 확인해요." }
    if model.needsAccess { return "이름은 미리 저장할 수 있어요. 모의 실행에는 위치 권한이 필요해요." }
    if model.readingName { return "현재 Wi-Fi 이름을 확인하고 있어요." }
    if model.ssid == nil { return "현재 Wi-Fi를 확인할 수 없어요. 연결을 확인해 주세요." }
    if dirty {
      if model.wantsQuality { return "오디오 사용 중이거나 전송량이 많으면 연결을 유지해요." }
      return rule.mode == .preview ? "저장하면 전환 조건만 확인해요." : "저장 전 전환 방향을 확인하세요. 전환할 때 잠시 끊길 수 있어요."
    }
    if model.priority.wiredFirst && model.latest?.wired == true {
      return "유선 연결이 우선이라 Wi-Fi 전환을 보류하고 있어요."
    }
    if model.ssid == rule.target { return "이미 우선 Wi-Fi를 사용 중이에요. 지금은 할 일이 없어요." }
    if model.ssid != rule.source { return "보조 Wi-Fi에 연결되면 조건을 확인해요." }
    switch model.lastHold {
    case .audio: return "오디오를 사용 중이라 연결을 유지해요. 끝나면 다시 확인할게요."
    case .transfer: return "데이터를 전송 중이라 연결을 유지해요. 줄어들면 다시 확인할게요."
    case .unknown: return "오디오나 전송 상태를 확인하지 못해 연결을 유지해요."
    case nil: break
    }
    return rule.mode == .preview
      ? "결과는 관측 기록 → 상태 변화 · 조치에서 볼 수 있어요." : "우선 Wi-Fi의 신호와 전환 조건을 확인하고 있어요."
  }
  var body: some View {
    let layout =
      compact ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(spacing: 16))
    layout {
      connections.padding(22).frame(minWidth: compact ? nil : 448, maxWidth: .infinity).paper().id(
        "connections")
      general.padding(22).frame(maxWidth: .infinity, alignment: .leading).paper().id("general")
    }.scrollTargetLayout()
      .onAppear { if !CommandLine.arguments.contains("--preview") { alerts.refresh() } }
      .onReceive(
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
      ) { _ in alerts.refresh() }
  }
  private var connections: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text("연결 전환").font(.system(size: 15, weight: .bold))
        Spacer()
        if dirty || model.configurationFailed {
          Text(model.configurationFailed ? "저장 실패" : "저장 전").font(.callout)
            .foregroundStyle(model.configurationFailed ? Color.warning : Color.detail)
          Button("되돌리기") { model.restoreDraft() }.foregroundStyle(Color.radio)
            .accessibilityLabel("저장된 연결 설정으로 되돌리기")
        } else {
          Text("현재 설정 · " + model.log.rules.mode.rawValue).font(.callout).foregroundStyle(
            Color.detail)
        }
      }.frame(minHeight: 18)
      GlassPicker(
        options: Mode.allCases, selection: $model.draftMode,
        name: { $0 == .monitor ? "관측만" : $0.rawValue }, small: true
      )
      .padding(.top, 15)
      if model.draftMode == .automatic {
        Toggle("연결 품질에 따라 전환", isOn: $model.draftQuality)
          .toggleStyle(.checkbox).font(.body.weight(.medium)).padding(.top, 16)
          .disabled(model.switching)
      }
      Text(explanation).font(.callout).foregroundStyle(Color.muted).fixedSize(
        horizontal: false, vertical: true
      ).frame(minHeight: 20)
        .padding(.top, 10)
      Divider().padding(.vertical, 16)
      HStack {
        Text(
          observing || !model.draft.valid
            ? "연결 우선순위" : "\(model.draft.source) → \(model.draft.target)"
        ).lineLimit(1).truncationMode(.middle).font(.system(size: 15, weight: .bold))
        Spacer()
        Text("위쪽이 우선이에요").fixedSize().foregroundStyle(Color.detail).font(
          .system(size: 12))
      }.frame(minHeight: 20)
      VStack(spacing: 0) {
        ForEach(Array(model.priority.order.enumerated()), id: \.element) { index, kind in
          if index > 0 { Divider() }
          connection(index, kind)
        }
      }.padding(.top, 6)
      Spacer(minLength: 4)
      if dirty || !observing || model.diskError || model.configurationFailed {
        HStack(spacing: 8) {
          Text(hint).font(.callout).foregroundStyle(Color.muted)
            .fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 0)
          if requestAccess {
            Button(model.access) {
              model.giveAccess()
            }.glassAction(primary: true).fixedSize()
          } else if model.wantsQuality && model.draftPair == nil && model.draft.valid
            && model.priority.preferred == .wifi
          {
            Button("내 Wi-Fi") { model.showingPlaces = true }.glassAction().disabled(model.switching)
          } else if dirty || model.configurationFailed {
            Button(model.configurationFailed ? "다시 저장" : "설정 저장") {
              if model.draftMode == .automatic { confirm = true } else { model.configure() }
            }.glassAction(primary: true).fixedSize().disabled(!model.canSaveDraft)
          } else if model.diskError {
            Button("기록 다시 저장") { model.save() }.glassAction().disabled(!model.busy.isEmpty)
          } else if model.draftMode == .preview {
            Button("결과 보기") { model.showEvents() }.glassAction()
          }
        }.padding(.top, 10).frame(minHeight: 48)
          .alert("자동 전환을 허용할까요?", isPresented: $confirm) {
            Button("취소", role: .cancel) {}
            Button("자동 전환 허용") { model.configure() }
          } message: {
            Text(
              model.wantsQuality
                ? "\(model.draft.source) → \(model.draft.target)\n두 곳 모두 요금 부담이 없는 일반 Wi-Fi인지 확인하세요. 두 접속 지점에서만 전환하며 오디오 사용과 전송량을 확인해요. 두 번 연속 개선이 없으면 최대 72시간 전환을 보류해요. 모든 통화를 감지할 수 없어 연결이 끊길 수 있어요."
                : "\(model.draft.source) → \(model.draft.target)\n현재 연결이 정상이어도 전환하며 잠시 끊길 수 있습니다. 오디오 사용이나 데이터 전송이 확인되면 보류하지만 모든 통화를 감지할 수는 없습니다. 인터넷 응답이 없으면 이전 Wi-Fi로 복귀를 시도합니다. 핫스팟은 모바일 데이터를 사용할 수 있습니다."
            )
          }
      }
    }.frame(maxHeight: .infinity, alignment: .top)
  }
  private func state(_ kind: Connection) -> String {
    if kind == .wired {
      guard let up = model.latest?.wired else { return "미확인" }
      return up ? "연결됨" : "연결 안 됨"
    }
    let phone = !model.alternateName.isEmpty && model.ssid == model.alternateName
    if model.sample?.active == true && (kind == .hotspot) == phone { return "사용 중" }
    return kind == .hotspot && model.alternateName.isEmpty ? "미설정" : "대기"
  }
  private func connection(_ index: Int, _ kind: Connection) -> some View {
    let title =
      kind == .wired ? "유선 연결" : kind == model.priority.preferred ? "우선 Wi-Fi" : "보조 Wi-Fi"
    let status = state(kind)
    return HStack(spacing: 10) {
      Text("\(index+1)").foregroundStyle(Color.detail).frame(width: 14)
      if observing || kind == .wired {
        Text(kind == .wired ? title : kind == .wifi ? "Wi-Fi" : "다른 Wi-Fi · 핫스팟").fontWeight(
          .semibold
        ).lineLimit(1).truncationMode(.middle)
        Text(status).font(.system(size: 12)).foregroundStyle(
          status == "사용 중" ? Color.good : .detail)
        if kind == .wired { Text("macOS 관리").font(.caption).foregroundStyle(Color.detail) }
      } else {
        NetworkField(
          title: title, preferred: kind == model.priority.preferred,
          selection: kind == .wifi ? $model.wifiName : $model.alternateName,
          model: model)
      }
      Spacer(minLength: 0)
      ForEach([-1, 1], id: \.self) { offset in
        let allowed = model.priority.order.indices.contains(index + offset)
        Button {
          model.priority.move(index, by: offset)
        } label: {
          Image(systemName: offset < 0 ? "chevron.up" : "chevron.down").font(
            .system(size: 11, weight: .bold)
          )
          .frame(width: 26, height: 30).contentShape(Rectangle())
        }.buttonStyle(GlassTool()).disabled(!allowed)
          .accessibilityLabel(title + (offset < 0 ? " 순위 올리기" : " 순위 내리기"))
      }
    }.frame(minHeight: observing && !dirty ? 62 : 57)
      .help(
        kind == .wired
          ? "유선 연결이 1순위이고 연결돼 있으면 Wi-Fi 전환을 보류합니다. macOS 서비스 순서는 바꾸지 않습니다."
          : "전환 모드에서 저장한 Wi-Fi 중 높은 순위의 망을 우선합니다.")
  }
  private var prioritizesSwitch: Bool {
    !model.qualityEnabled && model.log.rules.mode == .automatic
      && model.ssid == model.log.rules.source
  }
  private var recoveryExplanation: String {
    if !model.reconnectHint.isEmpty { return model.reconnectHint }
    if model.paused { return "관측을 재개하면 다시 확인해요." }
    if model.ssid == nil { return "Wi-Fi 이름 표시를 허용하고 연결을 확인하세요." }
    if model.log.rules.mode == .preview {
      return "모의 실행 중에는 꺼져 있어요. Wi-Fi가 하나라면 ‘관측만’을 선택하고 저장하세요."
    }
    if model.hasPlaceRule { return "여기서는 ‘내 Wi-Fi’의 장소별 규칙이 우선이에요." }
    if prioritizesSwitch { return "보조 Wi-Fi에서는 전환 규칙이 우선이에요. 우선 Wi-Fi에 연결한 뒤 켜세요." }
    if let grant = model.log.reconnect {
      if model.ssid != grant.name || model.latest?.accessPoint != grant.id {
        return "\(grant.name)에서 허용한 접속 지점으로 돌아오면 자동으로 재개해요."
      }
      if let end = model.log.extraChecksUntil(model.clock) {
        return "최근 두 번 개선이 이어지지 않아 " + end.formatted(date: .abbreviated, time: .shortened)
          + "까지 무응답을 3회 대신 5회 확인한 뒤 재연결해요."
      }
      return "\(grant.name)에서 공유기와 인터넷이 모두 응답하지 않을 때 이 Mac만 다시 연결해요."
    }
    return "공유기와 인터넷이 모두 응답하지 않을 때 이 Mac만 다시 연결해요."
  }
  private var recovery: some View {
    VStack(alignment: .leading, spacing: 3) {
      setting(
        "같은 Wi-Fi 자동 복구",
        Binding(
          get: { model.log.reconnect != nil },
          set: { enabled in
            if enabled { model.requestReconnect() } else { model.setReconnect(nil) }
          })
      )
      .disabled(
        model.switching
          || (model.log.reconnect == nil
            && (!model.busy.isEmpty || model.paused || model.ssid == nil
              || model.hasPlaceRule || model.log.rules.mode == .preview || prioritizesSwitch))
      )
      Text(model.busy == "저장된 Wi-Fi 확인 중" ? model.busy : recoveryExplanation)
        .font(.system(size: 12)).foregroundStyle(Color.muted).lineSpacing(3)
        .fixedSize(horizontal: false, vertical: true)
    }
    .onDisappear { model.reconnectRequest = nil }
    .alert(item: $model.reconnectRequest) { grant in
      Alert(
        title: Text("‘\(grant.name)’ 자동 복구를 켤까요?"),
        message: Text(
          "공유기와 인터넷이 연속 3회 응답하지 않으면 이 Mac에서 재연결을 시도해요. 두 번 연속 개선이 없으면 최대 24시간 동안 5회 확인해요. 전환과 합쳐 1시간에 최대 한 번이에요.\n\n통화와 파일 전송이 끊길 수 있어요. 이 Wi-Fi 이름과 접속 지점 식별값을 Mac에 저장해요."
        ),
        primaryButton: .default(Text("자동 복구 켜기")) { model.setReconnect(grant) },
        secondaryButton: .cancel(Text("취소")))
    }
  }
  private var general: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text("일반").font(.system(size: 15, weight: .bold))
        Spacer()
        Button("내 Wi-Fi") { model.showingPlaces = true }.foregroundStyle(Color.radio)
        Divider().frame(height: 13)
        Button {
          model.showingHome = true
        } label: {
          Label("집 공유기", systemImage: "wifi.router").foregroundStyle(Color.radio)
        }
      }
      recovery.padding(.top, 14)
      Divider().padding(.top, 12)
      setting("조치 필요 알림", Binding(get: { alerts.enabled }, set: alerts.setEnabled)).padding(
        .top, 15)
      Text("직접 해결해야 할 때만 방법을 한 번 알려 드려요. 잠깐 끊기거나 복구되면 조용히 기록해요.")
        .font(.system(size: 12)).foregroundStyle(Color.muted).lineSpacing(3).fixedSize(
          horizontal: false, vertical: true
        )
        .padding(.trailing, 42).padding(.top, 3)
      Button("알림 테스트") { alerts.test() }.glassAction().padding(.top, 12)
      Divider().padding(.vertical, 12)
      setting("로그인 시 실행", Binding(get: { model.login }, set: model.setLogin))
      if !model.loginHint.isEmpty {
        Text(model.loginHint).font(.caption).foregroundStyle(Color.warning)
      }
      Divider().padding(.vertical, 12)
      Text("Wi-Fi 이름 표시").fontWeight(.semibold)
      Text("Wi-Fi 이름을 읽을 때 위치 권한이 필요해요. 위치 좌표는 수집하지 않아요.")
        .font(.system(size: 12)).foregroundStyle(Color.muted).lineSpacing(3)
        .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
      if let name = model.ssid {
        Text(name).fontWeight(.semibold).lineLimit(1).padding(.top, 15)
      } else if model.readingName {
        Text("이름 확인 중…").foregroundStyle(Color.detail).padding(.top, 12)
      } else if !requestAccess {
        Button(model.access) {
          model.giveAccess()
        }
        .glassAction().padding(.top, 12)
      }
      Spacer(minLength: 6)
      HStack {
        Button("측정 방식과 개인정보") { privacy.toggle() }.foregroundStyle(Color.radio)
          .popover(isPresented: $privacy) {
            VStack(alignment: .leading, spacing: 12) {
              Text("측정 방식과 개인정보").font(.headline)
              Text(
                "30초마다 Wi-Fi 공유기와 1.1.1.1에 응답을 요청합니다. 외부 응답이 없으면 8.8.8.8도 확인합니다. 둘 다 응답이 없으면 1.1.1.1의 443번 포트에 TCP 연결만 확인합니다. 속도 측정은 누를 때만 networkQuality로 실행합니다."
              )
              Text(
                "집 공유기를 연결하면 해당 Wi-Fi에서 공유기의 인터넷 연결 상태와 전체 사용량을 읽어요. 공유기 식별값과 연결한 Wi-Fi 이름은 이 Mac에 저장하고, 기기별 내역은 수집하지 않아요."
              )
              Text(
                "연결 품질을 측정할 때 1.1.1.1에 ping 5개를 추가로 보내고 Mac에서 example.com을 조회합니다. DNS 응답 주소와 방문 기록은 수집하지 않습니다."
              )
              Text(
                "기록과 전환할 Wi-Fi 이름, 직접 등록한 장소와 자동 복구의 접속 지점 식별값을 이 Mac에 저장합니다. 주변 목록, 좌표, 암호는 저장하지 않습니다. 내 Wi-Fi에서 공공망 로그인 감지를 켜면 Apple에 HTTP로 연결을 확인합니다."
              )
              Text(
                "유선은 macOS가 관리합니다. 유선이 1순위이고 IPv4 주소가 있으면 Wi-Fi 전환을 보류합니다. 핫스팟은 이미 켜져 있고 이 Mac에 저장된 경우에만 연결할 수 있습니다."
              )
            }.frame(width: 320).padding(20)
          }
        Spacer()
        Text("wiup " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""))
          .foregroundStyle(Color.detail)
      }.font(.system(size: 12))
    }.frame(maxHeight: .infinity, alignment: .top)
  }
  private func setting(_ name: String, _ value: Binding<Bool>) -> some View {
    HStack {
      Text(name).fontWeight(.semibold).accessibilityHidden(true)
      Spacer()
      Toggle(name, isOn: value).labelsHidden().toggleStyle(.switch).accessibilityLabel(name)
    }.frame(minHeight: 26)
  }
}

private struct NetworkField: View {
  let title: String
  let preferred: Bool
  @Binding var selection: String
  @ObservedObject var model: Model
  @State private var choosing = false
  @State private var names: [String]?

  var body: some View {
    HStack(spacing: 6) {
      VStack(alignment: .leading, spacing: 3) {
        Text(title + (preferred ? " · 평소에 쓸 네트워크" : " · 전환을 시작할 곳"))
          .font(.caption).foregroundStyle(Color.detail)
        TextField("Wi-Fi 이름 입력", text: $selection)
          .textFieldStyle(.plain).fontWeight(.semibold).accessibilityLabel(title)
      }
      if selection == model.ssid && !selection.isEmpty && !model.needsAccess {
        Text("사용 중").font(.caption).foregroundStyle(Color.good).fixedSize()
      }
      Button("목록에서 선택") { choosing = true }
        .glassAction().fixedSize().accessibilityLabel(title + " 저장 목록에서 선택")
        .popover(isPresented: $choosing) {
          VStack(alignment: .leading, spacing: 10) {
            Text(title + " 선택").font(.headline)
            if model.needsAccess {
              Text("저장된 Wi-Fi를 고르려면 이름 표시를 허용해 주세요.")
              Button(model.access) {
                choosing = false
                model.giveAccess()
              }.glassAction()
            } else if let names {
              if names.isEmpty {
                Text("목록을 불러오지 못했어요. 저장된 이름을 직접 입력해 주세요.")
              } else {
                ScrollView {
                  LazyVStack(spacing: 2) {
                    ForEach(names, id: \.self) { name in
                      Button {
                        selection = name
                        choosing = false
                      } label: {
                        HStack {
                          Text(name).lineLimit(1).truncationMode(.middle)
                          Spacer()
                          if model.ssid == name { Text("사용 중").font(.caption) }
                          if selection == name { Image(systemName: "checkmark") }
                        }.padding(.horizontal, 8).frame(height: 30).contentShape(Rectangle())
                      }.buttonStyle(GlassTool())
                    }
                  }
                }.frame(height: min(208, CGFloat(names.count) * 32))
              }
            } else {
              ProgressView().controlSize(.small)
            }
          }
          .frame(width: 260, alignment: .leading).padding(16)
          .task(id: model.needsAccess) {
            names = nil
            guard !model.needsAccess else { return }
            let result = await Task.detached(priority: .userInitiated) {
              MacAdapter().savedChoices()
            }.value
            guard !Task.isCancelled, !model.needsAccess else { return }
            names = result.sorted { $0 == model.ssid && $1 != model.ssid }
          }
          .onDisappear { names = nil }
        }
    }
  }
}
