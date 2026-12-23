import SwiftUI
import WiupCore

@MainActor final class RecordsState: ObservableObject {
  enum SectionKind: String, CaseIterable {
    case samples = "자동 관측"
    case week = "주간 리포트"
    case events = "상태 변화 · 조치"
  }
  @Published var selected: [Date] = []
  @Published var section: SectionKind = .samples
  @Published var highOnly = false
  @Published var week: WeeklyPanel.Selection?
  @Published var weekAnchor: String?
  @Published var sampleAnchor: Date?
  @Published var eventAnchor: UUID?

  func reset() {
    selected = []
    highOnly = false
    week = nil
    weekAnchor = nil
    sampleAnchor = nil
    eventAnchor = nil
  }

  func prune(_ log: Journal, elevated: Set<Date>) {
    func visible(_ t: Date) -> Bool {
      (!highOnly || elevated.contains(t)) && log.samples.contains { $0.time == t }
    }
    if !selected.allSatisfy(visible) { selected.removeAll { !visible($0) } }
    if let sampleAnchor, !visible(sampleAnchor) { self.sampleAnchor = nil }
    if let eventAnchor, !log.events.contains(where: { $0.id == eventAnchor }) {
      self.eventAnchor = nil
    }
  }
}

struct RecordTabs: View {
  @Binding var selection: RecordsState.SectionKind
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    HStack(spacing: 8) {
      ForEach(RecordsState.SectionKind.allCases, id: \.self) { section in
        let selected = section == selection
        Button {
          guard !selected else { return }
          selection = section
        } label: {
          Text(section.rawValue)
            .font(.body.weight(selected ? .bold : .medium))
            .foregroundStyle(selected ? Color.bright : Color.detail)
            .fixedSize()
            .frame(minHeight: 38)
            .anchorPreference(key: SelectedLabel.self, value: .bounds) { selected ? $0 : nil }
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
    .overlayPreferenceValue(SelectedLabel.self) { bounds in
      GeometryReader { proxy in
        if let bounds {
          let frame = proxy[bounds]
          Underline(x: frame.minX, length: frame.width)
            .fill(Color.radio)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: selection)
        }
      }.allowsHitTesting(false).accessibilityHidden(true)
    }
  }

  private struct SelectedLabel: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
      value = nextValue() ?? value
    }
  }

  // Only the line moves. The labels and their click targets stay in place.
  private struct Underline: Shape {
    var x: CGFloat
    var length: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
      get { AnimatablePair(x, length) }
      set {
        x = newValue.first
        length = newValue.second
      }
    }
    func path(in rect: CGRect) -> Path {
      Path(roundedRect: CGRect(x: x, y: rect.maxY - 2, width: length, height: 2), cornerRadius: 1)
    }
  }
}

struct Records: View {
  @ObservedObject var model: Model
  @ObservedObject var state: RecordsState
  let compact: Bool
  @State private var clear = false

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 14) {
        RecordTabs(selection: $state.section)
        Spacer()
        if state.section == .samples {
          Toggle("응답이 느린 기록만", isOn: $state.highOnly).toggleStyle(.checkbox)
            .font(.system(size: 12)).foregroundStyle(Color.muted)
            .help("인터넷 응답이 직전 15분 중앙값의 1.5배 이상이고 5ms 이상 증가했거나 150ms를 넘은 기록")
        }
        Menu {
          Button("기록 모두 삭제…", role: .destructive) { clear = true }
            .disabled(!model.busy.isEmpty)
        } label: {
          Image(systemName: "ellipsis").frame(width: 34, height: 34)
            .background(Color.primary.opacity(0.08), in: Circle())
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 34, height: 34)
          .background(Color.primary.opacity(0.08), in: Circle()).accessibilityLabel("기록 관리")
      }.padding(.horizontal, 14).frame(height: 62)
      if state.section == .week {
        WeeklyPanel(model: model, selection: $state.week, anchor: $state.weekAnchor)
      } else if state.section == .events {
        ScrollView {
          LazyVStack(spacing: 0) {
            ImpactPanel(
              items: model.log.impacts ?? [], holds: model.log.holds, now: model.clock)
            ForEach(model.log.events) { item in
              HStack {
                Text(item.time.formatted(date: .abbreviated, time: .standard))
                  .foregroundStyle(Color.detail).frame(width: 206, alignment: .leading)
                Text(item.message)
                Spacer()
              }.padding(.horizontal, 22).padding(.vertical, 13)
                .overlay(alignment: .bottom) { Divider() }
            }

          }.scrollTargetLayout()
        }.scrollPosition(id: $state.eventAnchor, anchor: .top)
      } else {
        let rows = model.log.samples.reversed().filter {
          !state.highOnly || model.highLatency.contains($0.time)
        }
        let groups = Dictionary(grouping: rows) { Calendar.current.startOfDay(for: $0.time) }
        ScrollView {
          LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
            ForEach(groups.keys.sorted(by: >), id: \.self) { date in
              Section {
                ForEach(groups[date] ?? [], id: \.time) { sample in row(sample) }
              } header: {
                header(date)
              }
            }
            if rows.isEmpty {
              VStack(spacing: 12) {
                Text(state.highOnly ? "평소보다 응답이 느린 기록이 없어요." : "자동 관측을 시작하면 여기에 기록이 쌓여요.")
                  .foregroundStyle(Color.detail)
                if state.highOnly {
                  Button("전체 기록 보기") { state.highOnly = false }.glassAction()
                } else if model.paused {
                  Button("관측 재개") { model.togglePause() }.glassAction().disabled(
                    !model.busy.isEmpty)
                }
              }.padding(.top, 40)
            }
          }.scrollTargetLayout()
        }.scrollPosition(id: $state.sampleAnchor, anchor: .top)
        if !rows.isEmpty { comparison(rows) }
      }
    }.frame(maxHeight: .infinity).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
      .paper()
      .alert("측정 기록과 장소별 품질, 주간 집계, 활동을 모두 지울까요?", isPresented: $clear) {
        Button("취소", role: .cancel) {}
        Button("삭제", role: .destructive) {
          guard model.busy.isEmpty else { return }
          model.resetHistory()
        }
      }
      .onChange(of: state.highOnly) { _, only in
        state.sampleAnchor = nil
        if only { state.selected.removeAll { !model.highLatency.contains($0) } }
      }
  }

  private func header(_ day: Date) -> some View {
    HStack(spacing: 0) {
      Text(day.formatted(.dateTime.month().day().weekday(.wide))).frame(
        maxWidth: .infinity, alignment: .leading)
      Text("무선 신호 dBm").frame(width: compact ? 105 : 135, alignment: .trailing)
      Text("공유기 ms").frame(width: compact ? 84 : 118, alignment: .trailing)
      Text("인터넷 ms").frame(width: compact ? 84 : 118, alignment: .trailing)
      Text("상태").frame(width: compact ? 130 : 150, alignment: .trailing)
    }.font(.system(size: 12, weight: .medium)).foregroundStyle(Color.detail)
      .padding(.horizontal, 22).frame(height: 32).background { Rectangle().fill(Color.group) }
  }

  private func row(_ s: Sample) -> some View {
    let checked = state.selected.contains(s.time)
    let elevated = model.highLatency.contains(s.time)
    let health = s.health == .healthy
    let status = health ? (elevated ? "높음" : "정상") : s.health.rawValue
    return Button {
      if checked {
        state.selected.removeAll { $0 == s.time }
      } else {
        state.selected = Array((state.selected + [s.time]).suffix(2))
      }
    } label: {
      HStack(spacing: 0) {
        HStack(spacing: 11) {
          Image(systemName: checked ? "checkmark.square.fill" : "square")
            .font(.system(size: 16)).foregroundStyle(checked ? Color.radio : Color.detail)
          Text(s.time.formatted(date: .omitted, time: .standard))
        }.frame(maxWidth: .infinity, alignment: .leading)
        Text(number(Zone.wifi.value(s))).frame(width: compact ? 105 : 135, alignment: .trailing)
        Text(number(Zone.router.value(s))).frame(width: compact ? 84 : 118, alignment: .trailing)
        Text(number(Zone.internet.value(s))).foregroundStyle(elevated ? Color.radio : .bright)
          .fontWeight(elevated ? .bold : .medium).frame(
            width: compact ? 84 : 118, alignment: .trailing)
        Text(status).font(.system(size: 12)).foregroundStyle(
          !health ? Color.warning : elevated ? .radio : .detail
        )
        .frame(width: compact ? 130 : 150, alignment: .trailing)
      }.monospacedDigit().padding(.horizontal, 22).frame(minHeight: 40)
        .background { Rectangle().fill(checked ? Color.radio.opacity(0.10) : Color.clear) }
        .overlay(alignment: .bottom) { Color.primary.opacity(0.08).frame(height: 0.7) }
        .contentShape(Rectangle())
    }
    .accessibilityLabel(
      "\(s.time.formatted(date: .abbreviated, time: .standard)), 무선 신호 \(number(Zone.wifi.value(s))) dBm, 공유기 \(number(Zone.router.value(s))) ms, 인터넷 \(number(Zone.internet.value(s))) ms, \(status)"
    )
    .accessibilityAddTraits(checked ? .isSelected : [])
  }

  private func comparison(_ visible: [Sample]) -> some View {
    let pair = visible.filter { state.selected.contains($0.time) }.sorted { $0.time < $1.time }
    return VStack(spacing: 0) {
      if pair.count == 2 {
        QualityComparison(before: QualitySummary([pair[0]]), after: QualitySummary([pair[1]]))
          .padding(.top, 12)
      }
      HStack(spacing: compact ? 8 : 17) {
        if pair.count == 2 {
          let date: Date.FormatStyle.DateStyle =
            Calendar.current.isDate(pair[0].time, inSameDayAs: pair[1].time) ? .omitted : .numeric
          Text(
            pair[0].time.formatted(date: date, time: .standard) + " → "
              + pair[1].time.formatted(date: date, time: .standard)
          )
          .foregroundStyle(Color.muted).lineLimit(1).minimumScaleFactor(0.8)
          ForEach(Zone.allCases, id: \.self) { z in
            Text(
              (z == .wifi ? "신호" : z.rawValue) + " "
                + LatencyHistory.change(z, from: pair[0], to: pair[1])
            )
            .fontWeight(.semibold).fixedSize()
          }
        } else {
          Text(pair.isEmpty ? "\(visible.count)건 · 기록 두 개를 선택해 비교하세요" : "비교할 기록 1건 더 선택")
            .foregroundStyle(Color.muted)
        }
        Spacer(minLength: 0)
        if !pair.isEmpty { Button("선택 해제") { state.selected = [] }.glassAction() }
      }.frame(height: 54)
    }.font(.system(size: 12)).padding(.horizontal, 22).background {
      Rectangle().fill(Color.group)
    }
  }
}
