import SwiftUI
import WiupCore

struct TrendLine: View {
  let trend: Trend
  let color: Color
  let glow: Bool
  var body: some View {
    HStack(spacing: 6) {
      Canvas { ctx, size in
        let height = size.height - 12
        func position(_ point: Trend.Point) -> CGPoint {
          CGPoint(
            x: 1 + point.x * (size.width - 5),
            y: 6 + height * (trend.ceiling - point.value) / (trend.ceiling - trend.floor))
        }
        for y in [6, height + 6] {
          var grid = Path()
          grid.move(to: CGPoint(x: 0, y: y))
          grid.addLine(to: CGPoint(x: size.width, y: y))
          ctx.stroke(
            grid, with: .color(.primary.opacity(0.20)),
            style: StrokeStyle(lineWidth: 0.8, dash: [2.5, 2.5]))
        }
        // Isolate the luminous stroke so axes, labels and measurement gaps stay clear.
        let ink = glow ? Color.signalCore : color
        var strokeContext = ctx
        if glow {
          strokeContext.addFilter(.shadow(color: .signalBlue.opacity(0.95), radius: 3))
        }
        for span in trend.segments {
          let points = span.map(position)
          guard let start = points.first, let end = points.last else { continue }
          var line = Path()
          line.addLines(points)
          var area = line
          area.addLine(to: CGPoint(x: end.x, y: height + 6))
          area.addLine(to: CGPoint(x: start.x, y: height + 6))
          area.closeSubpath()
          if glow {
            ctx.fill(
              area,
              with: .linearGradient(
                Gradient(colors: [.signalBlue.opacity(0.34), .signalBlue.opacity(0)]),
                startPoint: CGPoint(x: 0, y: points.map(\.y).min() ?? start.y),
                endPoint: CGPoint(x: 0, y: height + 6)))
          } else {
            ctx.fill(area, with: .color(color.opacity(0.09)))
          }
          strokeContext.stroke(
            line, with: .color(ink),
            style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
          if points.count == 1 {
            strokeContext.fill(
              Path(ellipseIn: CGRect(x: start.x - 2, y: start.y - 2, width: 4, height: 4)),
              with: .color(ink))
          }
        }
        if let point = trend.extreme {
          let p = position(point)
          let mark = Path(ellipseIn: CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9))
          ctx.fill(mark, with: .color(ink))
          ctx.stroke(mark, with: .color(.sheet), lineWidth: 2)
        }
      }
      VStack(alignment: .trailing, spacing: 0) {
        Text("\(Int(trend.ceiling))")
        Spacer(minLength: 0)
        Text("\(Int(trend.floor))")
      }.font(.system(size: 11)).foregroundStyle(Color.detail).monospacedDigit().fixedSize(
        horizontal: true, vertical: false)
    }.accessibilityHidden(true)
  }
}
