import AppKit
import Combine
import WiupCore

@MainActor final class IndicatorMotion: ObservableObject {
  @Published private(set) var y = Indicator.inactive.restY
  @Published private(set) var state = Indicator.inactive
  var onFrame: (() -> Void)?
  private var timer: Timer?
  private var from = Indicator.inactive.restY
  private var start: TimeInterval = 0

  func update(_ next: Indicator, animated: Bool = true) {
    guard next != state else { return }
    timer?.invalidate()
    state = next
    if !animated {
      y = next.restY
      onFrame?()
      return
    }
    from = y
    start = ProcessInfo.processInfo.systemUptime
    let periodic = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] timer in
      MainActor.assumeIsolated {
        guard let self else {
          timer.invalidate()
          return
        }
        self.frame()
      }
    }
    timer = periodic
    RunLoop.main.add(periodic, forMode: .common)
    frame()
  }
  private func frame() {
    let time = ProcessInfo.processInfo.systemUptime - start
    let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    y = state.y(elapsed: time, from: from, reduceMotion: reduced)
    onFrame?()
    if reduced || (state != .repairing && time >= 0.36) {
      timer?.invalidate()
      timer = nil
    }
  }
}
