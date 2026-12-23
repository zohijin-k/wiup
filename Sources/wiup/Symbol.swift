import AppKit
import WiupCore

/// One set of proportions for the menu item, panel, guide and bundle icon.
/// All drawing is in a unit square with a top-left origin.
enum WiupSymbol {
  static func dotColor(_ state: Indicator) -> NSColor {
    switch state {
    case .normal: return NSColor(srgbRed: 52 / 255, green: 201 / 255, blue: 127 / 255, alpha: 1)
    case .degraded: return NSColor(srgbRed: 1, green: 73 / 255, blue: 89 / 255, alpha: 1)
    case .repairing: return NSColor(srgbRed: 1, green: 182 / 255, blue: 36 / 255, alpha: 1)
    case .inactive: return NSColor(srgbRed: 0.46, green: 0.50, blue: 0.56, alpha: 1)
    }
  }

  static func draw(in context: CGContext, state: Indicator, y: Double, ink: NSColor) {
    context.saveGState()
    defer { context.restoreGState() }
    context.setLineCap(.round)
    context.setLineWidth(0.196)
    context.setStrokeColor(ink.withAlphaComponent(state == .inactive ? 0.32 : 1).cgColor)
    context.move(to: CGPoint(x: 0.176, y: 0.377))
    context.addLine(to: CGPoint(x: 0.176, y: 0.557))
    context.addArc(
      center: CGPoint(x: 0.5, y: 0.557), radius: 0.324,
      startAngle: .pi, endAngle: 0, clockwise: true)
    context.addLine(to: CGPoint(x: 0.824, y: 0.377))
    context.strokePath()
    let rect = CGRect(x: 0.342, y: y - 0.158, width: 0.316, height: 0.316)
    let color = dotColor(state)
    if state == .inactive {
      context.setStrokeColor(color.cgColor)
      context.setLineWidth(0.072)
      context.strokeEllipse(in: rect.insetBy(dx: 0.036, dy: 0.036))
    } else {
      context.setFillColor(color.cgColor)
      context.fillEllipse(in: rect)
    }
  }

  static func image(
    _ state: Indicator, y: Double? = nil, ink: NSColor = .labelColor,
    size: CGFloat = 18
  ) -> NSImage {
    NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
      guard let context = NSGraphicsContext.current?.cgContext else { return false }
      context.saveGState()
      context.scaleBy(x: size, y: size)
      draw(in: context, state: state, y: y ?? state.restY, ink: ink)
      context.restoreGState()
      return true
    }
  }

  static func writeIconSet(_ folder: URL) throws {
    for size in [16, 32, 128, 256, 512] {
      for scale in [1, 2] {
        let n = size * scale
        guard
          let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0),
          let ctx = NSGraphicsContext(bitmapImageRep: rep)?.cgContext
        else { throw CocoaError(.fileWriteUnknown) }
        ctx.translateBy(x: 0, y: CGFloat(n))
        ctx.scaleBy(x: CGFloat(n) / 1024, y: -CGFloat(n) / 1024)
        ctx.setFillColor(NSColor(white: 0.042, alpha: 1).cgColor)
        ctx.addPath(
          CGPath(
            roundedRect: CGRect(x: 92, y: 92, width: 840, height: 840),
            cornerWidth: 190, cornerHeight: 190, transform: nil))
        ctx.fillPath()
        ctx.translateBy(x: 219, y: 219)
        ctx.scaleBy(x: 586, y: 586)
        draw(in: ctx, state: .normal, y: Indicator.normal.restY, ink: .white)
        let suffix = scale == 2 ? "@2x" : ""
        let name = "icon_\(size)x\(size)\(suffix).png"
        guard let data = rep.representation(using: .png, properties: [:]) else {
          throw CocoaError(.fileWriteUnknown)
        }
        try data.write(to: folder.appending(path: name))
      }
    }
  }
}
