import SwiftUI
import WiupCore

struct SecurityDetails: View {
  @ObservedObject var model: Model
  @State private var openFailed = false

  var body: some View {
    // Only advance the age of the displayed observation. Never start a network
    // test or a permission request just because this view is open.
    TimelineView(.periodic(from: .now, by: 5)) { context in
      let report = model.securityReport(at: context.date)
      VStack(alignment: .leading, spacing: 16) {
        HStack(spacing: 8) {
          Image(systemName: "shield").foregroundStyle(Color.radio)
          Text("Wi-Fi 보안").font(.title2.bold()).accessibilityAddTraits(.isHeader)
          Spacer()
          if let report {
            Text(report.sampledAt.formatted(date: .omitted, time: .standard) + " 관측")
              .font(.caption).monospacedDigit().foregroundStyle(Color.detail)
          }
        }
        if let report {
          ViewThatFits(in: .vertical) {
            content(report).fixedSize(horizontal: false, vertical: true)
            ScrollView { content(report) }
          }
        } else {
          VStack(alignment: .leading, spacing: 8) {
            Text("현재 연결을 확인할 수 없어요").font(.headline)
            Text("연결이 바뀌었거나 최근 90초 안에 확인한 정보가 없어요. 다음 관측을 기다리거나 지금 확인하세요.")
              .foregroundStyle(Color.muted)
          }.fixedSize(horizontal: false, vertical: true)
        }
        if openFailed {
          Text("시스템 설정에서 Wi-Fi를 직접 열어 주세요.").foregroundStyle(Color.warning)
        }
        HStack(spacing: 8) {
          Spacer()
          Button("닫기") { model.showingSecurity = false }.keyboardShortcut(.cancelAction)
            .glassAction()
          if let report {
            if report.offerAction {
              Button(report.action.label) {
                guard let fresh = model.securityReport(at: Date()), fresh == report else { return }
                if fresh.action == .access {
                  model.showingSecurity = false
                  model.giveAccess()
                } else if model.openWiFiSettings() {
                  model.showingSecurity = false
                } else {
                  openFailed = true
                }
              }.glassAction(primary: report.limited)
            }
          } else if !model.paused {
            Button(model.busy.isEmpty ? "지금 확인" : "확인 중…") { model.sampleNow() }
              .glassAction(primary: true).disabled(!model.busy.isEmpty || model.switching)
          }
        }
      }.frame(width: 456, alignment: .leading).frame(maxHeight: 460)
        .padding(24).background(Color.sheet).foregroundStyle(Color.bright)
        .font(.body).buttonStyle(.plain)
    }
  }

  private func content(_ report: SecurityReport) -> some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 8) {
        heading("확인된 사실 · 이 Mac 기준", icon: "list.bullet", tone: .radio)
        VStack(alignment: .leading, spacing: 8) {
          fact("Wi-Fi", model.ssid ?? "이름 미확인")
          fact("현재 보안 방식", report.modeName)
          fact("접속 지점", report.radio)
          fact("저장한 보안 기준", report.baseline)
          fact("로그인 검사", report.login.label)
        }.padding(16).background(Color.group, in: RoundedRectangle(cornerRadius: 14))
      }
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          heading(
            "위험 징후",
            icon: report.check.warning == nil ? "magnifyingglass" : "exclamationmark.shield",
            tone: report.check.warning == nil ? .radio : .warning)
          Spacer()
          if report.limited {
            Text("자동 전환·재연결 보류").font(.callout.weight(.medium)).foregroundStyle(Color.muted)
          }
        }
        Text(report.finding)
      }
      VStack(alignment: .leading, spacing: 8) {
        heading("확인할 수 없는 항목", icon: "questionmark.circle", tone: .detail)
        Text(report.limits).foregroundStyle(Color.muted)
      }
      Divider()
      Label(report.advice, systemImage: "arrow.right.circle")
        .font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

  private func heading(_ text: String, icon: String, tone: Color) -> some View {
    HStack(spacing: 8) {
      Image(systemName: icon).foregroundStyle(tone).accessibilityHidden(true)
      Text(text).font(.headline).accessibilityAddTraits(.isHeader)
    }
  }

  private func fact(_ key: String, _ value: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Text(key).foregroundStyle(Color.detail)
      Spacer(minLength: 8)
      Text(verbatim: value).fontWeight(.medium).multilineTextAlignment(.trailing)
        .lineLimit(2).truncationMode(.middle)
    }.accessibilityElement(children: .combine)
  }
}
