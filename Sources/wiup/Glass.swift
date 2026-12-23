import AppKit
import SwiftUI

// Keep the system material at its native opacity. Older toolchains can still
// instantiate AppKit's public glass view on a Mac running 26 or newer.
private struct AppKitGlass: NSViewRepresentable {
  let radius: CGFloat
  func makeNSView(context: Context) -> NSView {
    if #available(macOS 26, *),
      let type = NSClassFromString("NSGlassEffectView") as? NSView.Type
    {
      let view = type.init(frame: .zero)
      if view.responds(to: NSSelectorFromString("setCornerRadius:")) {
        view.setValue(radius, forKey: "cornerRadius")
        return view
      }
    }
    let view = NSVisualEffectView()
    view.material = .popover
    view.blendingMode = .withinWindow
    view.state = .active
    view.wantsLayer = true
    view.layer?.cornerRadius = radius
    view.layer?.masksToBounds = true
    return view
  }
  func updateNSView(_ nsView: NSView, context: Context) {
    nsView.appearance = NSAppearance(
      named: context.environment.colorScheme == .dark ? .darkAqua : .aqua)
  }
}

extension View {
  func glassGroup() -> some View {
    modifier(ControlMaterial())
  }
  func glassAction(primary: Bool = false) -> some View {
    buttonStyle(ActionStyle(primary: primary))
  }
}

private struct ActionStyle: ButtonStyle {
  let primary: Bool
  @Environment(\.isEnabled) private var enabled
  @State private var hover = false
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(primary ? .body.weight(.semibold) : .callout.weight(.semibold))
      .padding(.horizontal, primary ? 20 : 14).frame(minHeight: primary ? 36 : 30)
      .foregroundStyle(primary ? Color.page : Color.bright)
      .background(primary ? Color.bright : Color.clear, in: Capsule(style: .circular))
      .overlay {
        if !primary {
          Capsule(style: .circular).strokeBorder(Color.tabEdge).allowsHitTesting(false)
        }
      }
      .overlay(
        Capsule(style: .circular).fill(Color.primary.opacity(hover ? 0.08 : 0)).allowsHitTesting(
          false)
      )
      .contentShape(Capsule(style: .circular)).onHover { hover = $0 }
      .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.42)
  }
}
// Track each edge in tab units so a resize never changes the selected destination.
struct TabEdges {
  var left: CGFloat
  var right: CGFloat

  init(_ index: CGFloat) {
    left = index
    right = index
  }

  @KeyframesBuilder<TabEdges>
  func move(to target: CGFloat) -> some Keyframes<TabEdges> {
    let forward = target > (left + right) / 2
    let front = Spring(duration: 0.225, bounce: 0.12)
    let back = Spring(duration: 0.34, bounce: 0.28)
    KeyframeTrack(\.left) {
      SpringKeyframe(target, duration: 0.32, spring: forward ? back : front)
      CubicKeyframe(target, duration: 0.055, endVelocity: 0)
    }
    KeyframeTrack(\.right) {
      SpringKeyframe(target, duration: 0.32, spring: forward ? front : back)
      CubicKeyframe(target, duration: 0.055, endVelocity: 0)
    }
  }

  func frame(in size: CGSize, count: Int, spacing: CGFloat) -> CGRect {
    let step = (size.width + spacing) / CGFloat(max(1, count))
    let width = max(0, step - spacing)
    let shift = max(-0.12, min(0.48, right - left))
    let length = min(size.width, width * (1 + shift))
    let center = (left + right) / 2 * step + width / 2
    let inset = max(0, shift) * 3
    return CGRect(
      x: max(0, min(center - length / 2, size.width - length)),
      y: inset, width: length, height: max(0, size.height - 2 * inset))
  }
}

private struct TabHighlight: View {
  var target: CGFloat
  var count: Int
  var spacing: CGFloat
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  private struct Transition {
    let start: Date
    let timeline: KeyframeTimeline<TabEdges>

    init(from edges: TabEdges, to target: CGFloat, now: Date) {
      start = now
      timeline = KeyframeTimeline(initialValue: edges) { edges.move(to: target) }
    }
    func value(at date: Date) -> TabEdges {
      timeline.value(time: min(timeline.duration, max(0, date.timeIntervalSince(start))))
    }
  }
  @State private var transition: Transition?

  var body: some View {
    GeometryReader { proxy in
      if let transition, !reduceMotion {
        TimelineView(.animation) { context in
          highlight(transition.value(at: context.date), in: proxy.size)
        }
        .task(id: transition.start) {
          do {
            try await Task.sleep(for: .seconds(transition.timeline.duration))
            if self.transition?.start == transition.start { self.transition = nil }
          } catch { return }
        }
      } else {
        highlight(TabEdges(target), in: proxy.size)
      }
    }
    .onChange(of: target) { old, new in
      guard !reduceMotion else { return }
      let now = Date()
      // A second click can reverse the spring before the first click settles.
      let current = transition?.value(at: now) ?? TabEdges(old)
      transition = Transition(from: current, to: new, now: now)
    }
    .allowsHitTesting(false).accessibilityHidden(true)
  }

  private func highlight(_ edges: TabEdges, in size: CGSize) -> some View {
    let rect = edges.frame(in: size, count: count, spacing: spacing)
    let shape = Capsule(style: .circular)
    let stretch = min(1, abs(edges.right - edges.left) * 3)
    return shape.fill(Color.selection)
      .overlay(
        shape.fill(
          LinearGradient(
            colors: [.white.opacity(0.18 * stretch), .clear],
            startPoint: .top, endPoint: .center))
      )
      .overlay(shape.strokeBorder(Color.tabEdge))
      .frame(width: rect.width, height: rect.height)
      .position(x: rect.midX, y: rect.midY)
  }
}

struct GlassPicker<Value: Hashable>: View {
  let options: [Value]
  @Binding var selection: Value
  let name: (Value) -> String
  var small = false
  private let spacing: CGFloat = 1
  @Environment(\.layoutDirection) private var direction
  @Namespace private var tabs
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var body: some View {
    HStack(spacing: spacing) {
      ForEach(options, id: \.self) { option in
        Button {
          selection = option
        } label: {
          Text(name(option)).foregroundStyle(selection == option ? Color.bright : Color.muted).font(
            .system(size: small ? 12 : 13, weight: selection == option ? .bold : .medium)
          )
          .frame(maxWidth: .infinity).frame(minHeight: small ? 30 : 34).contentShape(
            Capsule(style: .circular)
          )
          .background {
            if small && selection == option {
              Capsule(style: .circular).fill(Color.selection)
                .overlay(Capsule(style: .circular).strokeBorder(Color.tabEdge))
                .matchedGeometryEffect(id: "selection", in: tabs)
            }
          }
        }.buttonStyle(GlassTool()).accessibilityAddTraits(selection == option ? .isSelected : [])
      }
    }
    .background {
      if !small, let index = options.firstIndex(of: selection) {
        let position = direction == .rightToLeft ? options.count - 1 - index : index
        TabHighlight(target: CGFloat(position), count: options.count, spacing: spacing).id(
          reduceMotion)
      }
    }
    .padding(3).background {
      if small {
        Capsule(style: .circular).fill(Color.controlBase)
      } else {
        Capsule(style: .circular).fill(.clear).glassGroup()
      }
    }
    .animation(small && !reduceMotion ? .easeOut(duration: 0.18) : nil, value: selection)
  }
}

struct GlassTool: ButtonStyle {
  @State private var hover = false
  @Environment(\.isEnabled) private var enabled
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .background(
        .primary.opacity(configuration.isPressed ? 0.14 : hover ? 0.07 : 0),
        in: Capsule(style: .circular)
      )
      .onHover { hover = $0 }.opacity(enabled ? 1 : 0.45)
  }
}

private struct ControlMaterial: ViewModifier {
  @Environment(\.accessibilityReduceTransparency) var solid
  @Environment(\.colorSchemeContrast) var contrast
  func body(content: Content) -> some View {
    content.background {
      if solid || contrast == .increased {
        Capsule(style: .circular).fill(Color.controlBase)
      } else if #available(macOS 26, *) {
        GeometryReader { geometry in
          AppKitGlass(radius: geometry.size.height / 2)
            .frame(width: geometry.size.width, height: geometry.size.height)
            .overlay(Color.controlBase.opacity(0.95))
            .clipShape(Capsule(style: .circular))
        }.allowsHitTesting(false)
      } else {
        Capsule(style: .circular).fill(.thinMaterial).overlay(
          Capsule(style: .circular).fill(Color.controlBase.opacity(0.91)))
      }
    }.overlay {
      if contrast == .increased {
        Capsule(style: .circular).strokeBorder(.primary.opacity(0.5)).allowsHitTesting(false)
      }
    }
  }
}
