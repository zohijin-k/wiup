import SwiftUI
import WiupCore

struct PlacesPanel: View {
  @ObservedObject var model: Model
  @State private var draft: Place?
  @State private var confirming = false
  @State private var removing = false
  @Environment(\.accessibilityReduceMotion) private var reduce
  init(model: Model, editing: Place? = nil) {
    self.model = model
    _draft = State(initialValue: editing)
  }
  private var book: PlaceBook { model.places }
  private var rows: [Place] {
    book.items.sorted { a, b in
      if (model.currentKey == a.key) != (model.currentKey == b.key) {
        return model.currentKey == a.key
      }
      return (a.stats(model.clock).last ?? .distantPast)
        > (b.stats(model.clock).last ?? .distantPast)
    }
  }
  private func closeEditor(_ place: Place? = nil) {
    model.placeError = ""
    withAnimation(reduce ? nil : .easeInOut(duration: 0.17)) { draft = place }
  }
  private func save(_ place: Place) {
    var next = book
    if next[place.key] == nil && (model.currentKey != place.key || model.paused) {
      model.placeError = "연결이 바뀌었어요. 돌아가서 현재 Wi-Fi를 확인하세요."
      return
    }
    guard next.save(place) else {
      model.placeError = "별칭은 32자까지 쓸 수 있어요. 이미 등록한 접속 지점과 비상 연결 선택을 확인하세요."
      return
    }
    if model.editPlaces(next) { closeEditor() }
  }
  private func describe(_ p: Place) -> String {
    if book.isTarget(p.key) { return "비상용 · 관측만" }
    switch p.mode {
    case .standard:
      let rules = model.log.rules
      if rules.mode == .preview { return "모의 실행" }
      if rules.mode == .automatic && rules.source == p.key.name {
        return model.requiresRenewal ? "품질 전환 보류" : model.qualityEnabled ? "품질 전환" : "자동 전환"
      }
      return model.log.reconnect == p.key ? "자동 복구 켜짐" : "기본 설정"
    case .observe: return "관측만"
    case .backup: return "비상 연결"
    }
  }
  private func rowDetail(_ p: Place) -> String {
    let duplicate = book.items.contains { $0.key.name == p.key.name && $0.key != p.key }
    if !duplicate && p.key.name == p.label { return describe(p) }
    let suffix = duplicate ? " · " + String(p.id.suffix(5)) : ""
    return p.key.name + suffix + " · " + describe(p)
  }
  private func summary(_ p: Place) -> some View {
    let stats = p.stats(model.clock)
    let ms = stats.median.map { "\($0) ms" } ?? "—"
    let rate = stats.percent.map { "응답 \($0)%" } ?? "응답 대기"
    return Button {
      closeEditor(p)
    } label: {
      HStack(spacing: 12) {
        Image(systemName: model.currentKey == p.key ? "wifi" : "mappin.and.ellipse")
          .foregroundStyle(model.currentKey == p.key ? Color.radio : Color.detail).frame(width: 20)
        VStack(alignment: .leading, spacing: 5) {
          HStack(spacing: 6) {
            Text(p.label).font(.headline).lineLimit(1).truncationMode(.middle)
            if model.currentKey == p.key {
              Text("사용 중").foregroundStyle(Color.radio).font(.caption).fixedSize()
            }
          }
          Text(rowDetail(p)).foregroundStyle(Color.detail).lineLimit(1)
            .truncationMode(.middle)
        }
        Spacer(minLength: 0)
        VStack(alignment: .trailing, spacing: 5) {
          Text(stats.count == 0 ? "관측 대기" : rate).fontWeight(.semibold)
          Text(stats.count == 0 ? "다음 관측부터" : "\(ms) · \(stats.count)회").foregroundStyle(
            Color.detail)
        }.monospacedDigit().fixedSize()
        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.detail)
      }.frame(minHeight: 57).contentShape(Rectangle())
    }.help(p.label + " · " + rowDetail(p)).accessibilityElement(children: .combine)
      .accessibilityHint("장소 이름과 연결 방식을 편집합니다.")
  }
  @ViewBuilder private var registration: some View {
    if model.paused {
      Button("관측 재개") { model.togglePause() }.glassAction()
    } else if let key = model.currentKey {
      if book[key] == nil {
        VStack(alignment: .leading, spacing: 10) {
          Label(key.name, systemImage: "wifi").font(.title3.bold()).lineLimit(2)
          if book.items.count >= 24 {
            Text("24곳이 등록돼 있어요. 사용하지 않는 장소를 지우면 더 등록할 수 있어요.")
          } else if let plan = model.suggestion {
            Text(plan.reason).foregroundStyle(Color.muted).lineSpacing(2).fixedSize(
              horizontal: false, vertical: true)
            if plan.choice == .reconnect {
              Text("재연결과 전환은 합쳐서 한 시간에 한 번까지 시도해요. 통화나 전송이 끊길 수 있어요.")
                .font(.callout).foregroundStyle(Color.detail).fixedSize(
                  horizontal: false, vertical: true)
            }
            Text("Wi-Fi 이름과 접속 지점 식별값, 연결 품질은 이 Mac에만 저장해요.").foregroundStyle(Color.muted)
              .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 16) {
              let checking = model.busy == "추천 설정 확인 중"
              Button {
                model.applySetup(plan)
              } label: {
                ZStack {
                  Text(plan.action).opacity(checking ? 0 : 1).accessibilityHidden(checking)
                  if checking { Text("확인 중…") }
                }
              }.glassAction(primary: true).disabled(!model.busy.isEmpty || model.switching)
              Button("직접 설정") {
                closeEditor(
                  Place(key: key, label: key.name, personal: model.latest?.personal == true))
              }.foregroundStyle(Color.radio).disabled(checking)
            }
          } else {
            Text(
              book.items.contains(where: { $0.id == key.id })
                ? "같은 접속 지점이 다른 이름으로 등록돼 있어요. 기존 장소를 확인하세요." : "현재 연결을 다시 확인하고 있어요."
            ).foregroundStyle(Color.detail)
          }
        }.padding(.vertical, 4)
      }
    } else {
      Text("현재 접속 지점을 확인하려면 Wi-Fi에 연결하고 이름 표시를 허용해 주세요.").fixedSize(
        horizontal: false, vertical: true)
      Button(model.access) { model.giveAccess() }.glassAction().disabled(!model.busy.isEmpty)
    }
  }
  private var list: some View {
    VStack(alignment: .leading, spacing: 12) {
      registration
      if let key = model.currentKey, book[key] != nil, model.log.reconnect == key {
        HStack {
          Text("이 Wi-Fi에 재연결을 허용했어요.").foregroundStyle(Color.muted)
          Spacer()
          Button("자동 복구 끄기") {
            model.setReconnect(nil)
            model.placeError = model.reconnectHint
            if model.log.reconnect == nil { model.notice = "자동 복구를 껐어요." }
          }.foregroundStyle(Color.radio).disabled(model.switching || !model.busy.isEmpty)
        }
      }
      if !rows.isEmpty {
        Text("최근 7일 · 장소별 최대 240회 · 응답 시간 중앙값").foregroundStyle(Color.detail).font(.caption)
        VStack(spacing: 0) {
          ForEach(rows) { p in
            Divider()
            summary(p)
          }
        }
      }
      Divider()
      HStack {
        Text("공공 Wi-Fi 로그인 감지").fontWeight(.semibold).accessibilityHidden(true)
        Spacer()
        Toggle(
          "공공 Wi-Fi 로그인 감지",
          isOn: Binding(
            get: { model.portalEnabled }, set: { _ = model.editPlaces(book, portal: $0) })
        )
        .labelsHidden().toggleStyle(.switch).disabled(model.switching)
      }
      Text("새 공공망에 접속하거나 인터넷 응답이 없으면 Apple에 연결을 확인해요. 로그인 징후가 두 번 이어질 때만 알려요.")
        .font(.callout).foregroundStyle(Color.detail).lineSpacing(2).fixedSize(
          horizontal: false, vertical: true)
    }
  }
  @ViewBuilder private func performance(_ place: Place) -> some View {
    let ref = place.reference(before: model.clock.addingTimeInterval(0.001))
    if let median = ref.median {
      Text("평소 응답 \(Int(median.rounded())) ms · \(ref.count)회").monospacedDigit().foregroundStyle(
        Color.muted)
    } else {
      Text(ref.count >= 20 ? "평소 응답을 파악하고 있어요 · 9분 이상 관측 필요" : "평소 응답을 파악하고 있어요 · \(ref.count)/20회")
        .foregroundStyle(Color.muted)
    }
    let coverage = place.coverage(model.clock)
    if coverage.seconds >= 60 {
      let minutes = Int(coverage.seconds / 60)
      let slow = Int(coverage.slow.rounded())
      let outage = Int(coverage.outage.rounded())
      Text("관측 \(minutes)분 중 지연 약 \(slow)초 · 무응답 약 \(outage)초")
        .font(.callout).foregroundStyle(Color.detail).monospacedDigit()
        .help("20~90초 간격으로 이어진 관측에서 직전 상태가 지속됐다고 추정해요.")
    }
  }
  @ViewBuilder private func editor(_ place: Place) -> some View {
    let previous = book[place.key]
    let targets = book.targets(for: place)
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Label(place.key.name, systemImage: "wifi").font(.headline).lineLimit(1).truncationMode(
          .middle)
        Spacer()
        Text("접속 지점 · " + place.id.suffix(5)).font(.caption).foregroundStyle(Color.detail)
      }
      TextField(
        "장소 이름",
        text: Binding(get: { draft?.label ?? "" }, set: { draft?.label = String($0.prefix(32)) })
      ).textFieldStyle(.roundedBorder)
        .accessibilityLabel("장소 이름")
      if let previous {
        performance(previous)
        let stats = previous.stats(model.clock)
        if stats.count > 0 {
          HStack(spacing: 4) {
            ForEach(Array(stats.recent.enumerated()), id: \.offset) { _, ok in
              Capsule().fill(ok ? Color.radio : Color.detail).frame(maxWidth: .infinity).frame(
                height: ok ? 16 : 4)
            }
          }.frame(height: 16, alignment: .bottom).accessibilityHidden(true)
          Text("최근 7일 · \(stats.count)회 중 \(stats.replies)회 응답 · 그래프는 최신 \(stats.recent.count)회")
            .foregroundStyle(Color.detail).font(.caption).monospacedDigit()
        }
      }
      Divider()
      if book.isTarget(place.key) {
        Text("비상용 Wi-Fi로 지정돼 있어요. 여기서는 자동 전환과 재연결을 쉬어요.")
      } else {
        Picker(
          "연결 방식",
          selection: Binding(
            get: { draft?.mode ?? .standard },
            set: { mode in
              draft?.configure(mode, target: targets.first?.key)
            })
        ) {
          Text("기본 설정 따르기").tag(Place.Mode.standard)
          Text("여기서는 관측만").tag(Place.Mode.observe)
          if !targets.isEmpty { Text("끊기면 비상 연결").tag(Place.Mode.backup) }
        }.pickerStyle(.menu).buttonStyle(.bordered)
        if place.mode == .backup {
          Picker(
            "비상용 Wi-Fi",
            selection: Binding(
              get: { draft?.target?.id ?? "" },
              set: { id in
                draft?.configure(.backup, target: targets.first(where: { $0.id == id })?.key)
              })
          ) {
            ForEach(targets) { candidate in
              Text("\(candidate.label) · \(candidate.key.name) · \(candidate.id.suffix(5))").tag(
                candidate.id)
            }
          }.pickerStyle(.menu).buttonStyle(.bordered)
          Text("외부 응답이 3회 연속 없으면 선택한 망으로 전환을 시도해요. 핫스팟은 미리 켜 두세요. 모바일 데이터가 사용될 수 있어요.")
          if model.log.rules.mode == .preview {
            Text("모의 실행 중에는 비상 연결을 쉬어요.").foregroundStyle(Color.warning)
          }
        } else if place.mode == .observe {
          Text("여기서는 자동 전환과 재연결을 멈추고 품질만 기록해요.")
        } else if !place.personal {
          Text("공개망과 기업용 망은 비상 연결에 사용할 수 없어요.")
        } else if targets.isEmpty {
          Text("비상 연결을 쓰려면 저장된 다른 개인용 Wi-Fi나 핫스팟에 한 번 연결해 ‘내 Wi-Fi’에 등록하세요.")
        } else {
          Text("자동 관리의 기본 규칙을 적용해요. 인터넷이 끊길 때만 전환하려면 비상 연결을 선택하세요.")
        }
      }
    }.foregroundStyle(Color.muted).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
  }
  private func editorActions(_ place: Place) -> some View {
    let previous = book[place.key]
    let metered =
      place.mode == .backup && (previous?.target != place.target || previous?.mode != .backup)
    return HStack {
      if previous != nil {
        Button("장소 삭제") { removing = true }.foregroundStyle(Color.warning)
      }
      Spacer()
      Button("취소") { closeEditor() }.glassAction()
      Button(previous == nil ? "등록" : "저장") {
        if metered { confirming = true } else { save(place) }
      }.glassAction(primary: true).disabled(
        model.switching || place.label.trimmingCharacters(in: .whitespaces).isEmpty)
    }
    .alert("비상 연결을 허용할까요?", isPresented: $confirming) {
      Button("취소", role: .cancel) {}
      Button("전환 허용") { save(place) }
    } message: {
      Text(
        "\(place.key.name) → \(place.target?.name ?? "") · \(place.target?.id.suffix(5) ?? "")\n이 두 접속 지점에서는 기존 자동 전환과 재연결을 쉬어요. 통화가 끊기거나 데이터 요금이 발생할 수 있어요. 전환은 1시간에 최대 한 번이고, 원래 망으로 돌아가려면 직접 선택해야 해요."
      )
    }
    .alert("‘\(place.label)’ 장소를 삭제할까요?", isPresented: $removing) {
      Button("취소", role: .cancel) {}
      Button("장소와 기록 삭제", role: .destructive) {
        var next = book
        next.remove(place.key)
        if model.editPlaces(next) { closeEditor() }
      }
    } message: {
      Text(
        "장소별 품질 기록과 규칙을 삭제하고 이곳에 기본 설정을 적용해요. 이곳을 비상용으로 쓰던 장소는 관측만 해요. Mac에 저장된 Wi-Fi는 유지돼요."
          + (model.log.reconnect == place.key ? " 자동 복구 허용도 유지돼요. 자동 관리에서 끌 수 있어요." : ""))
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text(draft.map { book[$0.key] == nil ? "Wi-Fi 등록" : "장소 설정" } ?? "내 Wi-Fi").font(
          .system(size: 20, weight: .bold))
        Spacer()
        Button {
          if draft != nil { closeEditor() } else { model.showingPlaces = false }
        } label: {
          Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).frame(
            width: 26, height: 26
          ).background(Color.group, in: Circle())
        }.keyboardShortcut(.cancelAction).accessibilityLabel(draft == nil ? "닫기" : "편집 취소")
      }
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          if let draft { editor(draft) } else { list }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 3).padding(
          .horizontal, 3)
      }.scrollBounceBehavior(.basedOnSize).id(draft?.id)
      if !model.placeError.isEmpty {
        Text(model.placeError).foregroundStyle(Color.warning).fixedSize(
          horizontal: false, vertical: true
        )
        .accessibilityLabel("저장 실패. " + model.placeError)
      }
      if let draft { editorActions(draft) }
    }.padding(20).frame(width: 480, height: 394).background(Color.sheet).foregroundStyle(
      Color.bright
    )
    .font(.body).buttonStyle(.plain).interactiveDismissDisabled(draft != nil)
    .onDisappear { model.placeError = "" }
  }
}
