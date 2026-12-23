import SwiftUI
import WiupCore

struct Comparison: View {
  @ObservedObject var model: Model
  @State private var pending: SignalComparison?
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Text("다른 Wi-Fi 비교").font(.system(size: 20, weight: .bold))
        Spacer()
        Button {
          model.comparison = nil
        } label: {
          Image(systemName: "xmark").font(.system(size: 12, weight: .bold))
            .frame(width: 26, height: 26).background(Color.group, in: Circle())
        }.accessibilityLabel("닫기").keyboardShortcut(.cancelAction)
      }
      switch model.comparison {
      case .access:
        Text(
          model.needsAccess
            ? "저장된 Wi-Fi 이름과 신호를 비교하려면 macOS 위치 권한을 허용해 주세요. 좌표와 비교 목록은 저장하지 않아요."
            : "Wi-Fi 연결과 시스템 설정의 위치 서비스에서 wiup 권한을 확인한 뒤 다시 시도해 주세요."
        )
        .fixedSize(horizontal: false, vertical: true).lineSpacing(3)
        HStack {
          if model.needsAccess {
            Button(model.access) { model.giveAccess() }
              .glassAction(primary: true)
          } else {
            Text("현재 Wi-Fi 이름을 확인할 수 없어요.").foregroundStyle(Color.detail)
            Spacer()
            retry
          }
        }
      case .searching:
        HStack(spacing: 12) {
          ProgressView().controlSize(.small)
          Text("이 Mac에 저장된 Wi-Fi의 신호를 확인하고 있어요.")
        }.padding(.vertical, 10)
      case .failed(let reason):
        Text(reason).fixedSize(horizontal: false, vertical: true)
        retry
      case .result(let survey):
        results(survey)
      case nil: EmptyView()
      }
    }.font(.system(size: 13, weight: .medium)).foregroundStyle(Color.bright)
      .buttonStyle(.plain).padding(22).frame(width: 444).background(Color.sheet)
      .alert(
        "이번만 Wi-Fi를 전환할까요?",
        isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
        presenting: pending
      ) { survey in
        Button("취소", role: .cancel) {}
        Button("이번만 전환") {
          if let best = survey.suggestion { model.confirmSwitch(survey, target: best.name) }
        }
      } message: { survey in
        Text(
          "\(survey.current.name) → \(survey.suggestion?.name ?? "")\n통화나 전송이 끊길 수 있어요. 알고 있는 망인지 확인해 주세요. 핫스팟은 모바일 데이터를 쓸 수 있어요. 전환 후 인터넷 응답이 없으면 기존 Wi-Fi로 복귀를 시도해요. 자동 관리 설정은 유지돼요."
        )
      }
  }

  private var retry: some View {
    Button("다시 비교") { model.compareSignals() }.glassAction().disabled(!model.busy.isEmpty)
  }
  private func line(_ radio: RadioReading, label: String, color: Color) -> some View {
    HStack(spacing: 10) {
      Image(systemName: "wifi").foregroundStyle(color)
      Text(radio.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle).help(radio.name)
      Spacer(minLength: 4)
      Text(label).font(.system(size: 12)).foregroundStyle(color)
      Text("\(radio.dbm) dBm").monospacedDigit().frame(width: 78, alignment: .trailing)
    }.frame(minHeight: 42).accessibilityElement(children: .combine)
  }

  private func sortedRadios(_ survey: SignalComparison) -> [RadioReading] {
    guard let candidate = survey.suggestion else { return Array(survey.alternatives.prefix(3)) }
    return [candidate] + Array(survey.alternatives.filter { $0 != candidate }.prefix(2))
  }
  @ViewBuilder private func results(_ survey: SignalComparison) -> some View {
    let best = survey.suggestion
    let blocked =
      model.diskError
      || model.log.lastAction.map { Date().timeIntervalSince($0) < Policy.cooldown } == true
    VStack(alignment: .leading, spacing: 0) {
      line(survey.current, label: "현재 연결", color: .radio)
      ForEach(sortedRadios(survey), id: \.name) { radio in
        Divider()
        let gain = radio.dbm - survey.current.dbm
        line(
          radio, label: gain == 0 ? "비슷함" : "\(abs(gain)) dB " + (gain > 0 ? "강함" : "약함"),
          color: radio == best ? .good : .detail)
      }
    }
    if let best {
      Text("‘\(best.name)’의 신호가 \(best.dbm-survey.current.dbm) dB 더 강해요.")
        .fixedSize(horizontal: false, vertical: true).fontWeight(.semibold)
      if let stats = survey.history[best.name], stats.reliable, let median = stats.median {
        Text("최근 \(stats.count)회 중 \(stats.replies)회 응답 · 중앙값 \(median) ms").foregroundStyle(
          Color.radio
        ).monospacedDigit()
      }
    } else if !survey.sourceEligible {
      Text("현재 Wi-Fi가 저장된 WPA2·WPA3 개인용 망인지 확인할 수 없어 전환을 제안하지 않아요.")
    } else if survey.alternatives.isEmpty {
      Text("근처에 비교할 수 있는 다른 저장된 Wi-Fi가 없어요. 불편하다면 공유기 가까이에서 다시 확인해 보세요.")
    } else {
      Text("신호와 최근 품질을 함께 봤을 때 추천할 연결이 없어요.")
    }
    Text("저장된 WPA2·WPA3 개인용 망의 신호를 비교해요. 신호가 강해도 인터넷 속도는 다를 수 있어요.")
      .foregroundStyle(Color.detail).font(.system(size: 12)).lineSpacing(3).fixedSize(
        horizontal: false, vertical: true)
    if blocked && best != nil {
      Text(model.diskError ? "기록을 저장할 수 없어 전환을 보류했어요." : "마지막 시도 후 1시간 동안 전환을 쉬어요.")
        .foregroundStyle(Color.warning)
    }
    HStack {
      retry
      Spacer()
      if best != nil && !blocked {
        Button("전환 검토") { pending = survey }.glassAction(primary: true).disabled(
          !model.busy.isEmpty)
      }
    }
    .task(id: survey.time) {
      do {
        try await Task.sleep(for: .seconds(max(0, 60 + survey.time.timeIntervalSinceNow)))
      } catch { return }
      if model.comparison == .result(survey) {
        pending = nil
        model.comparison = .failed("신호를 확인한 지 1분이 지났어요. 다시 비교해 주세요.")
      }
    }
  }
}
