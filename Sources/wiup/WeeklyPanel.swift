import SwiftUI
import WiupCore

struct WeeklyPanel: View {
  @ObservedObject var model: Model
  struct Selection: Equatable {
    let date: Date
    let hour: Int
  }
  @Binding var selection: Selection?
  @Binding var anchor: String?

  var body: some View {
    let report = (model.log.weekly ?? WeeklyHistory()).report(now: model.clock)
    let totals = report.summary
    if totals.total == 0 {
      ContentUnavailableView(
        "주간 기록을 기다리고 있어요", systemImage: "calendar",
        description: Text("Wi-Fi가 기본 연결일 때 자동 관측한 결과가 여기에 쌓여요."))
    } else {
      GeometryReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
              metric("최근 7일 관측", totals.total)
              metric("인터넷 지연", totals.slow)
              metric("인터넷 무응답", totals.missing)
              metric("공유기 지연", totals.routerSlow)
              metric("약한 무선 신호", totals.weak)
            }.padding(.top, 5).id("summary")
            Divider()
            HStack(spacing: 11) {
              Text("시간대별 인터넷 응답").fontWeight(.semibold)
              Spacer()
              legend("관측 없음", .group)
              legend("정상", .radio.opacity(0.45))
              legend("지연·무응답", .warning)
            }.id("legend")
            VStack(spacing: 4) {
              HStack(spacing: 4) {
                Color.clear.frame(width: 76, height: 15)
                ForEach(0..<24, id: \.self) { h in
                  Text(h % 3 == 0 ? String(format: "%02d", h) : "")
                    .frame(maxWidth: .infinity).font(.system(size: 11)).foregroundStyle(
                      Color.detail)
                }
              }
              ForEach(report.days, id: \.date) { day in
                HStack(spacing: 4) {
                  Text(
                    day.date.formatted(.dateTime.month(.twoDigits).day(.twoDigits).weekday(.short))
                  )
                  .lineLimit(1).minimumScaleFactor(0.75)
                  .frame(width: 76, alignment: .leading).foregroundStyle(Color.muted)
                  ForEach(0..<24, id: \.self) { hour in
                    cell(day, hour)
                  }
                }.frame(height: min(40, max(18, (proxy.size.height - 261) / 7)))
              }
            }.id("hours")
            details(report, totals: totals).id("details")
          }.scrollTargetLayout().font(.system(size: 12)).monospacedDigit()
            .padding(.horizontal, 22).padding(.bottom, 16)
        }.scrollPosition(id: $anchor, anchor: .top).scrollBounceBehavior(.basedOnSize)
      }
    }
  }
  private func metric(_ title: String, _ value: Int) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(title).foregroundStyle(Color.detail)
      Text("\(value)건").font(.system(size: 19, weight: .semibold))
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
  private func legend(_ label: String, _ color: Color) -> some View {
    HStack(spacing: 4) {
      RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 11, height: 11)
      Text(label).foregroundStyle(Color.detail)
    }
  }
  private func describe(_ counts: QualityCounts) -> String {
    "관측 \(counts.total)건  ·  지연 \(counts.slow)건  ·  무응답 \(counts.missing)건"
  }
  private func cell(_ day: WeeklyReport.Day, _ hour: Int) -> some View {
    let counts = day.hours[hour]
    let slot = Selection(date: day.date, hour: hour)
    let label =
      day.date.formatted(date: .abbreviated, time: .omitted) + " \(hour)시  " + describe(counts)
    let color: Color =
      counts.total == 0 ? .group : counts.issues == 0 ? .radio.opacity(0.45) : .warning
    return Button {
      selection = selection == slot ? nil : slot
    } label: {
      RoundedRectangle(cornerRadius: 4).fill(color)
        .overlay {
          if counts.issues > 0 { Circle().fill(Color.sheet).frame(width: 5, height: 5) }
        }
        .overlay {
          if selection == slot {
            RoundedRectangle(cornerRadius: 4).strokeBorder(Color.bright, lineWidth: 2)
          }
        }
        .contentShape(Rectangle())
    }.disabled(counts.total == 0)
      .accessibilityHidden(counts.total == 0)
      .accessibilityLabel(label).accessibilityAddTraits(selection == slot ? .isSelected : [])
      .help(counts.total > 0 ? label : "관측 없음")
  }
  private func details(_ report: WeeklyReport, totals: QualityCounts) -> some View {
    HStack(spacing: 14) {
      VStack(alignment: .leading, spacing: 6) {
        if let selection, let day = report.days.first(where: { $0.date == selection.date }) {
          let c = day.hours[selection.hour]
          Text(
            "\(day.date.formatted(date: .abbreviated, time: .omitted)) \(selection.hour)시  ·  \(describe(c))"
          ).fontWeight(.semibold)
          Text("공유기 지연 \(c.routerSlow)건  ·  약한 신호 \(c.weak)건").foregroundStyle(Color.muted)
        } else {
          if let pattern = report.recurring {
            Text("최근 7일 중 \(pattern.days)일은 \(pattern.hour)시~\(pattern.hour+1)시에 지연이나 무응답이 반복됐어요.")
              .fontWeight(.semibold)
          } else {
            Text(totals.issues == 0 ? "관측한 시간에 인터넷 지연과 무응답이 없었어요." : "아직 여러 날 반복된 시간대는 없어요.")
              .fontWeight(.semibold)
          }
          Text("한 칸을 선택하면 해당 시간의 측정 결과를 볼 수 있어요.").foregroundStyle(Color.muted)
        }
      }.fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
      if selection != nil {
        Button("주간 요약") { selection = nil }.glassAction()
      } else {
        Button("다른 Wi-Fi 비교하기") { model.compareSignals() }
          .glassAction().disabled(!model.busy.isEmpty || model.paused)
      }
    }.padding(.top, 12).overlay(alignment: .top) { Divider() }
  }
}
