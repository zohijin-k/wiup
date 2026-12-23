import SwiftUI
import WiupCore

private func formattedMetric(_ value: Double?, unit: String) -> String {
  guard let value else { return "—" }
  let digits = value == 0 ? "0" : value < 0.1 ? "<0.1" : String(format: "%.1f", value)
  return digits + unit
}

struct QualityStrip: View {
  let sample: Sample?
  let experience: Experience?
  let report: SpeedComparison?
  @State private var info = false

  private func item(_ title: String, _ value: String) -> some View {
    HStack(spacing: 7) {
      Text(title).foregroundStyle(Color.detail)
      Text(value).monospacedDigit().fontWeight(.semibold)
    }.accessibilityElement(children: .combine)
  }

  var body: some View {
    let current = sample?.quality
    Button {
      info.toggle()
    } label: {
      HStack(spacing: 12) {
        Text("체감 품질").fontWeight(.semibold)
        Spacer()
        item("패킷 손실", formattedMetric(current?.echoes?.loss, unit: "%"))
        Spacer()
        item("지터", formattedMetric(current?.echoes?.jitter, unit: " ms"))
        Spacer()
        item("DNS", formattedMetric(current?.lookupMS, unit: " ms"))
        Image(systemName: "info.circle").foregroundStyle(Color.radio)
      }.font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.85)
        .frame(minHeight: 48).contentShape(Rectangle())
    }
    .help("최근 5분의 응답과 직접 측정한 속도 비교 보기")
    .popover(isPresented: $info) {
      ExperienceDetails(experience: experience, report: report)
    }
  }
}

struct SpeedSummary: View {
  let report: SpeedComparison
  let experience: Experience?
  @State private var show = false
  var body: some View {
    let time = report.speed.time
    Button {
      show = true
    } label: {
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 4) {
          Text(report.headline ?? "인터넷 속도").font(.system(size: 14, weight: .semibold))
          Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.radio)
        }
        Text(
          time.formatted(
            date: Calendar.current.isDateInToday(time) ? .omitted : .abbreviated, time: .shortened)
            + " 측정"
        )
        .font(.system(size: 12)).foregroundStyle(Color.detail)
      }.contentShape(Rectangle())
    }.help("속도 측정 결과와 평소 속도 비교 보기")
      .popover(isPresented: $show) { ExperienceDetails(experience: experience, report: report) }
  }
}

struct ExperienceDetails: View {
  let experience: Experience?
  let report: SpeedComparison?
  @State private var expanded = false

  private func row(_ label: String, _ value: String) -> some View {
    HStack {
      Text(label).foregroundStyle(.secondary)
      Spacer()
      Text(value).monospacedDigit().fontWeight(.medium)
    }.accessibilityElement(children: .combine)
  }
  private func mbps(_ previous: Double?, _ latest: Double) -> String {
    (previous.map { String(format: "%.1f → ", $0) } ?? "") + String(format: "%.1f Mbps", latest)
  }
  @ViewBuilder private var observations: some View {
    Text("체감 품질").font(.title3.bold())
    if let e = experience {
      if let issue = e.finding {
        Text(issue.title).font(.headline)
        if issue.isTransfer, let evidence = e.evidence { Text(evidence).monospacedDigit() }
        Text(issue.hint)
      } else {
        Text("현재 반복되는 응답 이상은 감지되지 않았어요.")
      }
      row("최근 5분 · \(e.count)회 검사", "\(e.count * 5)개 중 \(e.missed)개 응답 누락")
      if e.longestGap >= 2 { row("응답 사이 연속 누락", "최대 \(e.longestGap)개") }
      if let peak = e.peak { row("가장 느린 응답", formattedMetric(peak, unit: " ms")) }
    } else {
      Text("같은 Wi-Fi에서 자동 관측이 이어지면 최근 5분의 응답을 요약해요. Wi-Fi 이름과 접속 지점을 확인할 수 있어야 해요.")
    }
  }
  @ViewBuilder private var manual: some View {
    if let report {
      let speed = report.speed
      HStack {
        Text("직접 측정").font(.headline)
        Spacer()
        Text(speed.time.formatted(date: .abbreviated, time: .shortened)).font(.caption)
          .foregroundStyle(.secondary)
      }
      if let title = report.headline, let hint = report.guidance {
        Text(title).fontWeight(.semibold)
        Text(hint)
      }
      Text(
        report.count >= 3
          ? "최근 7일 중 이전 \(report.count)회 중앙값 → 이번 측정"
          : "등록한 Wi-Fi에서 지난 7일간 이전 측정이 3회 이상이면 평소 속도와 비교해요."
      ).font(.callout).foregroundStyle(.secondary)
      row("받기", mbps(report.typicalDown, speed.down))
      row("보내기", mbps(report.typicalUp, speed.up))
      if let rpm = speed.rpm { row("전송 중 분당 왕복 횟수", "\(Int(rpm.rounded())) RPM") }
      if let idle = speed.idleHTTP, let loaded = speed.loadedHTTP {
        row("HTTP 응답 · 대기 → 전송 중", String(format: "%.1f → %.1f ms", idle, loaded))
      }
    } else {
      Text("‘속도 측정’을 누르면 받기와 보내기를 따로 볼 수 있어요. 데이터 사용량이 많아요.")
    }
  }
  var body: some View {
    ViewThatFits(in: .vertical) {
      details.fixedSize(horizontal: false, vertical: true)
      ScrollView { details }
    }.frame(width: 368).frame(maxHeight: 490).padding(20)
  }
  private var details: some View {
    VStack(alignment: .leading, spacing: 10) {
      observations
      Divider().padding(.vertical, 2)
      manual
      Divider().padding(.vertical, 2)
      Text("이 Mac의 연결만 확인해요. 휴대폰이나 특정 앱의 상태는 알 수 없어요.").foregroundStyle(.secondary)
      DisclosureGroup("측정 방법", isExpanded: $expanded) {
        VStack(alignment: .leading, spacing: 8) {
          Text("패킷 손실은 1.1.1.1로 보낸 ping 5개 중 응답이 없던 비율이에요. ping이 차단돼도 손실로 보일 수 있어요.")
          Text("지터는 연속해서 받은 두 응답의 왕복 시간 차이를 절댓값으로 평균 낸 수치예요.")
          Text("DNS는 Mac이 example.com 주소를 찾는 데 걸린 시간이에요. 캐시가 있으면 더 짧아져요.")
          Text(
            "위 그래프는 기본 검사 결과예요. 체감 품질은 이어서 보낸 ping 5개를 쓰고, 전송량이 적었던 검사 5회 이상과 비교해요. 전송과 지연이 겹쳐도 원인이 같다고 단정할 수 없어요. RPM은 높을수록 전송 중 더 자주 응답했다는 뜻이에요."
          )
          Text("확인할 수 없는 값은 —로 표시하거나 생략해요. 이 수치만으로 Wi-Fi를 바꾸거나 알림을 보내지 않아요.")
        }.padding(.top, 8).font(.callout)
      }
    }.frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
  }
}

struct QualityComparison: View {
  let before: QualitySummary
  let after: QualitySummary
  private func metric(_ name: String, _ a: Double?, _ b: Double?, _ unit: String) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(name).foregroundStyle(Color.detail)
      HStack(spacing: 5) {
        Text(formattedMetric(a, unit: unit)).foregroundStyle(Color.muted)
        Image(systemName: "arrow.right").font(.system(size: 10)).foregroundStyle(Color.detail)
        Text(formattedMetric(b, unit: unit)).fontWeight(.semibold)
      }.monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
    }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
  }
  var body: some View {
    HStack(spacing: 10) {
      metric("인터넷 응답", before.latency, after.latency, " ms")
      metric("패킷 손실", before.loss, after.loss, "%")
      metric("지터", before.jitter, after.jitter, " ms")
      metric("DNS", before.dns, after.dns, " ms")
    }.font(.system(size: 12))
  }
}

struct ImpactPanel: View {
  let items: [Impact]
  var holds: HoldHistory? = nil
  let now: Date
  @State private var chosen: UUID?
  private var index: Int { items.firstIndex { $0.id == chosen } ?? 0 }

  private func step(_ offset: Int) -> some View {
    Button {
      let other = index + offset
      if items.indices.contains(other) { chosen = items[other].id }
    } label: {
      Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
        .frame(width: 48, height: 48).contentShape(Circle())
    }.buttonStyle(GlassTool()).disabled(!items.indices.contains(index + offset))
      .accessibilityLabel(offset < 0 ? "더 최근 결과" : "이전 결과")
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      let stats = ImpactSummary(items, now: now)
      HStack {
        Text("자동 관리 결과").font(.system(size: 15, weight: .bold)).accessibilityAddTraits(.isHeader)
        Spacer()
        Text("최근 7일 · 최대 100건").foregroundStyle(Color.detail).font(.callout)
      }
      if stats.attempts > 0 {
        HStack(alignment: .top, spacing: 16) {
          outcome("자동 조치", stats.attempts)
          outcome("직후 개선", stats.improved)
          outcome("5분 뒤에도 개선", stats.sustained)
        }.padding(.vertical, 8)
        Text(
          "응답 회복 \(stats.recovered)건  ·  지연 감소 \(stats.faster)건"
            + (stats.medianReduction.map { " (중앙값 " + formattedMetric($0, unit: " ms") + ")" } ?? "")
            + "  ·  전환 없이 회복 \(stats.unassisted)건"
        )
        .font(.callout).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
        if stats.pending + stats.interrupted > 0 {
          Text(
            [
              stats.pending > 0 ? "5분 확인 중 \(stats.pending)건" : nil,
              stats.interrupted > 0 ? "확인 중단 \(stats.interrupted)건" : nil,
            ].compactMap { $0 }.joined(separator: "  ·  ")
          ).foregroundStyle(Color.detail)
        }
      } else if !items.isEmpty {
        Text("자동 조치 없음   ·   전환 없이 회복 \(stats.unassisted)건").foregroundStyle(Color.muted)
      }
      if let held = holds?.summary(now: now) {
        Text("최근 30일 우선 전환 보류  ·  " + held)
          .font(.callout).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
      }
      if items.isEmpty {
        Text("아직 기록된 조치가 없어요. 자동 조치가 이뤄지면 전후 차이와 5분 뒤 결과가 여기에 표시돼요.")
          .foregroundStyle(Color.detail).fixedSize(horizontal: false, vertical: true)
      } else {
        let item = items[index]
        Divider()
        HStack(spacing: 8) {
          Text(item.origin.title).foregroundStyle(Color.radio)
          Text(item.time.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(
            Color.detail)
          Spacer()
          if items.count > 1 {
            step(-1)
            Text("\(index+1) / \(items.count)").font(.caption).monospacedDigit()
            step(1)
          }
        }
        if let reduction = item.reductionMS {
          Text("응답 시간이 \(formattedMetric(reduction,unit:" ms")) 줄었어요.").fontWeight(.semibold)
        } else if let seconds = item.secondsToReply {
          Text("첫 무응답부터 응답 회복까지 약 \(seconds)초").fontWeight(.semibold)
        } else {
          Text(item.result.title).fontWeight(.semibold)
        }
        if item.followUp == .noGain, let finding = item.finding {
          Label("5분 확인 중 관측 · " + finding.title, systemImage: "magnifyingglass")
            .foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
          Text(finding.advice).fixedSize(horizontal: false, vertical: true)
        } else if let result = item.followUp {
          Label(result.title, systemImage: result == .sustained ? "checkmark.circle" : "clock")
            .foregroundStyle(result == .sustained ? Color.radio : Color.muted)
        } else if item.result == .recovered || item.result == .lower,
          item.origin != .manual && item.origin != .unassisted
        {
          Text("이 기록에는 5분 뒤 결과가 없어요.").foregroundStyle(Color.detail)
        }
        if item.followUp == .noGain && item.finding == nil {
          Text(
            item.origin == .reconnect
              ? "다시 느려지면 같은 Wi-Fi를 쓰는 다른 기기도 느린지 확인해 보세요."
              : "새 연결도 계속 느리면 ‘연결 도구’에서 다른 Wi-Fi와 비교해 보세요."
          )
          .fixedSize(horizontal: false, vertical: true)
        }
        QualityComparison(before: item.before, after: item.after)
        Text(footnote(item)).foregroundStyle(Color.detail).font(.system(size: 12))
          .fixedSize(horizontal: false, vertical: true)
      }
    }.padding(16).background(Color.page, in: RoundedRectangle(cornerRadius: 14))
      .padding(.horizontal, 16).padding(.bottom, 16)
  }

  private func outcome(_ name: String, _ count: Int) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(name).font(.callout).foregroundStyle(Color.muted)
      Text("\(count)건").font(.title2.bold()).monospacedDigit()
    }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
  }

  private func footnote(_ item: Impact) -> String {
    let count = "이전 \(item.before.count)회 → 직후 \(item.after.count)회"
    switch item.result {
    case .checking: return count + " · 이후 관측 3회가 쌓이면 결과를 표시해요."
    case .interrupted: return count + " · 연속 관측이 끊겨 비교를 마치지 못했어요."
    case .failed: return "원래 Wi-Fi로 돌아왔는지 확인할 수 없어요."
    case .rollback, .retained: return count + " · 이후 값은 원래 연결에서 측정했어요."
    default: return count + " · 응답과 DNS는 중앙값이에요. —는 측정값이 없다는 뜻이에요."
    }
  }
}
