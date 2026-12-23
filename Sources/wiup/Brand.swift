import SwiftUI
import WiupCore

struct LiveMark: View {
  @Environment(\.colorScheme) private var theme
  @ObservedObject var motion: IndicatorMotion
  var inset: CGFloat = 5
  var body: some View {
    Image(
      nsImage: WiupSymbol.image(
        motion.state, y: motion.y, ink: theme == .dark ? .white : .black, size: 80)
    )
    .resizable().scaledToFit().padding(inset)
    .accessibilityHidden(true)
  }
}

/// The lowercase wordmark follows the geometry of the supplied drawing.
struct Wordmark: View {
  var body: some View {
    Canvas { ctx, size in
      ctx.scaleBy(x: size.width / 856, y: size.height / 380)
      var path = Path()
      let w: [(Double, Double)] = [
        (0, 95), (55, 95), (96, 217), (138, 95), (177, 95), (219, 217), (260, 95), (315, 95),
        (240, 296), (201, 296), (157.5, 178), (114, 296), (75, 296),
      ]
      path.move(to: .init(x: 0, y: 95))
      for (x, y) in w.dropFirst() { path.addLine(to: CGPoint(x: x, y: y)) }
      path.closeSubpath()
      path.addEllipse(in: CGRect(x: 332.5, y: 0, width: 62, height: 62))
      path.addRect(CGRect(x: 336, y: 95, width: 55, height: 201))
      path.move(to: CGPoint(x: 428, y: 95))
      path.addLine(to: CGPoint(x: 483, y: 95))
      path.addLine(to: CGPoint(x: 483, y: 208))
      path.addCurve(
        to: CGPoint(x: 555, y: 208), control1: CGPoint(x: 483, y: 263),
        control2: CGPoint(x: 555, y: 263))
      path.addLine(to: CGPoint(x: 555, y: 95))
      path.addLine(to: CGPoint(x: 610, y: 95))
      path.addLine(to: CGPoint(x: 610, y: 208))
      path.addCurve(
        to: CGPoint(x: 428, y: 208), control1: CGPoint(x: 610, y: 331),
        control2: CGPoint(x: 428, y: 331))
      path.closeSubpath()
      path.addRect(CGRect(x: 647, y: 95, width: 55, height: 285))
      ctx.fill(path, with: .color(.primary))
      var bowl = Path(ellipseIn: CGRect(x: 662, y: 91, width: 194, height: 209))
      bowl.addEllipse(in: CGRect(x: 698, y: 141, width: 102, height: 109))
      ctx.fill(bowl, with: .color(.primary), style: FillStyle(eoFill: true))
    }.accessibilityLabel("wiup")
  }
}

/// This view owns only a motion clock. It cannot access the network adapter.
struct MotionDemo: View {
  @StateObject private var demo = IndicatorMotion()
  @State private var playing = false

  var body: some View {
    HStack(spacing: 10) {
      LiveMark(motion: demo).frame(width: 40, height: 40)
      VStack(alignment: .leading, spacing: 3) {
        Text("떠오르는 점").font(.headline)
        Text(playing ? "예시 · " + demo.state.rawValue : "나빠지면 내려가고, 좋아지면 떠올라요.")
          .font(.caption).foregroundStyle(.secondary)
      }
      Spacer(minLength: 0)
      Button(playing ? "중지" : "재생") { playing.toggle() }
        .buttonStyle(.bordered)
        .accessibilityLabel(playing ? "미리보기 중지" : "상태 변화 미리보기")
    }
    .task(id: playing) {
      guard playing else {
        demo.update(.normal, animated: false)
        return
      }
      do {
        demo.update(.degraded)
        try await Task.sleep(for: .seconds(1.2))
        demo.update(.repairing)
        try await Task.sleep(for: .seconds(2.9))
        demo.update(.normal)
        try await Task.sleep(for: .seconds(1.2))
        playing = false
      } catch { return }
    }
    .onDisappear { demo.update(.inactive, animated: false) }
  }
}

/// The dot reports overall health. The arcs show only the Wi-Fi radio reading.
struct SignalMark: View {
  let motion: IndicatorMotion
  let level: Int
  let glow: Bool
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.colorSchemeContrast) private var contrast
  var body: some View {
    ZStack {
      LiveMark(motion: motion).frame(width: 81, height: 81).offset(y: 28)
      ForEach(1...3, id: \.self) { i in
        let radius = CGFloat(7 + i * 18)
        let lit = i <= level
        let illuminated = glow && lit
        let plain = lit ? Color.radio : Color.primary.opacity(contrast == .increased ? 0.30 : 0.17)
        let colors: [Color] =
          illuminated ? [.signalBlue, .signalCore, .signalBlue] : [plain, plain, plain]
        Circle().trim(from: 0.625, to: 0.875)
          .stroke(
            LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing),
            style: StrokeStyle(lineWidth: 7, lineCap: .round)
          )
          .frame(width: radius * 2, height: radius * 2)
          .shadow(color: .signalBlue.opacity(illuminated ? 0.85 : 0), radius: 4)
          .shadow(color: .signalBlue.opacity(illuminated ? 0.48 : 0), radius: 12)
      }
    }
    .frame(width: 130, height: 138)
    .animation(reduced ? nil : .easeOut(duration: 0.18), value: level)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("무선 신호")
    .accessibilityValue(level == 0 ? "미확인" : "3칸 중 \(level)칸")
    .help(level == 0 ? "무선 신호 미확인" : "무선 신호 세기 · 3칸 중 \(level)칸")
  }
}
