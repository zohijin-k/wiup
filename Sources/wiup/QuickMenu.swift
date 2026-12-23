import AppKit
import WiupCore

enum QuickCommand: Equatable {
  case security, monitor, compare, home, places, settings, history, resetSize, login, test, quit
  case theme(WindowTheme)
  case resolve(Remedy.Destination)
}

/// A native status item menu. Only its summary uses a custom view.
@MainActor final class QuickMenu: NSObject, NSMenuDelegate {
  let menu = NSMenu(title: "wiup")
  private let model: Model
  private let command: (QuickCommand) -> Void
  private var manual: Sample?
  private var checking = false
  private var tracking = false
  private var theme: WindowTheme

  init(model: Model, theme: WindowTheme, command: @escaping (QuickCommand) -> Void) {
    self.model = model
    self.theme = theme
    self.command = command
    super.init()
    menu.autoenablesItems = false
    menu.delegate = self
  }

  private var status: QuickStatus {
    QuickStatus(
      model.monitor, paused: model.paused, repairing: model.repairing,
      manual: manual, checking: checking || (model.sample == nil && !model.busy.isEmpty),
      remedy: model.remedy, tcpReached: model.tcpReached, slowdown: model.slowdown,
      personalTitle: model.personalTitle, experience: model.experienceFinding,
      watch: model.earlySignal)
  }

  func menuWillOpen(_ menu: NSMenu) { tracking = true }
  func menuDidClose(_ menu: NSMenu) { tracking = false }

  func refreshIfOpen() {
    guard tracking, let row = menu.items.first else { return }
    updateHeader(row)
  }

  private func expireManualResult() {
    if let manual,
      model.paused || manual.time <= (model.log.samples.last?.time ?? .distantPast)
        || !(0...30).contains(model.clock.timeIntervalSince(manual.time))
    {
      self.manual = nil
    }
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    guard menu === self.menu else { return }
    model.clock = Date()
    model.refreshMissingName()
    menu.removeAllItems()
    let header = NSMenuItem()
    menu.addItem(header)
    updateHeader(header)
    menu.addItem(.separator())
    add(menu, "자세히 보기", "rectangle.3.group", .monitor)
    add(menu, "자동 관리", "slider.horizontal.3", .settings)
    let more = submenu(menu, "더 보기", "ellipsis.circle")
    add(more, "Wi-Fi 보안", "shield", .security).isEnabled = model.canShowSecurity
    add(more, "내 Wi-Fi", "mappin.and.ellipse", .places).isEnabled =
      model.comparison == nil && !model.showingSecurity && !model.showingHome
    add(more, "집 공유기", "wifi.router", .home).isEnabled =
      model.comparison == nil && !model.showingSecurity && !model.showingPlaces
    add(more, "관측 기록", "clock.arrow.circlepath", .history)
    add(more, "다른 Wi-Fi 비교하기", "wifi", .compare).isEnabled = canCheck
    let check = more.addItem(withTitle: "지금 확인", action: #selector(checkNow), keyEquivalent: "")
    check.target = self
    check.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
    check.isEnabled = canCheck
    more.addItem(.separator())
    let settings = submenu(more, "앱 설정", "gearshape")
    let modes = submenu(settings, "화면 모드", "circle.lefthalf.filled")
    for mode in WindowTheme.allCases {
      add(modes, mode.title, nil, .theme(mode)).state = mode == theme ? .on : .off
    }
    add(settings, "기본 창 크기로", "arrow.down.right.and.arrow.up.left", .resetSize)
    add(settings, "테스트 알림 보내기", "bell", .test)
    add(settings, "로그인 시 wiup 실행", "power.circle", .login).state = model.login ? .on : .off
    add(more, "wiup 종료", "power", .quit).isEnabled = !model.switching
  }

  private var canCheck: Bool {
    !checking && !model.paused && model.busy.isEmpty && model.comparison == nil
      && !model.showingSecurity && !model.showingHome && !model.showingPlaces
  }

  @discardableResult
  private func add(_ menu: NSMenu, _ title: String, _ symbol: String?, _ value: QuickCommand?)
    -> NSMenuItem
  {
    let row = menu.addItem(
      withTitle: title, action: value == nil ? nil : #selector(select(_:)), keyEquivalent: "")
    row.target = self
    row.representedObject = value
    if let symbol { row.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    return row
  }

  private func submenu(_ parent: NSMenu, _ title: String, _ symbol: String) -> NSMenu {
    let child = NSMenu(title: title)
    child.autoenablesItems = false
    add(parent, title, symbol, nil).submenu = child
    return child
  }

  @objc private func select(_ sender: NSMenuItem) {
    guard let choice = sender.representedObject as? QuickCommand else { return }
    if case .theme(let mode) = choice { theme = mode }
    command(choice)
  }

  @objc private func checkNow() {
    guard canCheck else { return }
    checking = true
    if let row = menu.items.first { updateHeader(row) }
    model.sampleNow { [weak self] sample in
      guard let self else { return }
      self.manual = sample
      self.checking = false
      if let row = self.menu.items.first { self.updateHeader(row) }
    }
  }

  @objc private func actOnStatus() {
    switch status.action {
    case .check: checkNow()
    case .resume:
      guard model.paused, model.busy.isEmpty else { return }
      menu.cancelTracking()
      manual = nil
      model.togglePause()
    case .compare:
      guard canCheck else { return }
      menu.cancelTracking()
      command(.compare)
    case .resolve(let destination):
      guard canCheck else { return }
      menu.cancelTracking()
      command(.resolve(destination))
    case nil: break
    }
  }

  private func updateHeader(_ row: NSMenuItem) {
    expireManualResult()
    let state = status
    let normal =
      state.indicator == .normal && manual == nil && model.monitor.advice == .stable
      && model.experienceFinding == nil && model.earlySignal == nil && model.personalTitle == nil
      && model.slowdown == nil
    let showName = normal && (!model.needsAccess || CommandLine.arguments.contains("--preview"))
    let name = showName ? model.ssid?.components(separatedBy: .controlCharacters).joined() : nil
    let suffix =
      (normal ? model.protection.map { "  ·  " + $0.caption } : nil)
      ?? (name.flatMap { $0.isEmpty ? nil : "  ·  " + $0 } ?? "")
    let securityStatus = manual == nil && !checking ? model.securityStatus : nil
    row.title = securityStatus ?? (state.title + suffix)
    let header = MenuSummary(title: row.title, state: state, showHint: !normal)
    header.button?.target = self
    header.button?.action = #selector(actOnStatus)
    header.button?.isEnabled = state.action == .resume ? model.busy.isEmpty : canCheck
    row.view = header
    row.setAccessibilityLabel(
      securityStatus ?? (state.title + (normal ? suffix : " · " + state.hint)))
  }
}

/// Match MAPI's glass status capsule while leaving menu material and appearance to macOS.
@MainActor final class MenuSummary: NSView {
  private(set) var button: NSButton?
  init(title: String, state: QuickStatus, showHint: Bool) {
    let width: CGFloat = 254
    let label = NSTextField(labelWithString: title)
    label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
    label.textColor = .labelColor
    label.lineBreakMode = .byTruncatingTail
    label.maximumNumberOfLines = 1
    label.sizeToFit()
    let base: CGFloat = showHint ? (state.action == nil ? 32 : 42) : 0
    super.init(frame: NSRect(x: 0, y: 0, width: width, height: 44 + base))
    let rect = NSRect(x: 5, y: base + 4, width: width - 10, height: 36)
    let content = NSView(frame: rect)
    content.wantsLayer = true
    let dot = NSImageView(frame: NSRect(x: 12, y: 12, width: 12, height: 12))
    dot.image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(paletteColors: [WiupSymbol.dotColor(state.indicator)]))
    content.addSubview(dot)
    label.frame = NSRect(
      x: 32, y: floor((36 - label.frame.height) / 2),
      width: rect.width - 42, height: label.frame.height)
    content.addSubview(label)
    if #available(macOS 26, *),
      !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
      !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast,
      let kind = NSClassFromString("NSGlassEffectView") as? NSView.Type,
      kind.instancesRespond(to: NSSelectorFromString("setCornerRadius:"))
    {
      let glass = kind.init(frame: rect)
      glass.setValue(18.0, forKey: "cornerRadius")
      addSubview(glass)
    }
    // Keep text above the composited material, even when vibrancy is unavailable.
    addSubview(content)
    guard showHint else { return }
    var available = width - 28
    if let action = state.action {
      let text: String
      switch action {
      case .check: text = "연결 상태 새로고침"
      case .resume: text = "관측 재개"
      case .compare: text = "Wi-Fi 비교"
      case .resolve(let destination): text = destination.label
      }
      let control = NSButton(title: text, target: nil, action: nil)
      if action == .check,
        let icon = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: text)
      {
        control.image = icon
        control.imagePosition = .imageOnly
        control.bezelStyle = .circular
        control.toolTip = text
        control.setAccessibilityLabel(text)
      } else {
        control.bezelStyle = .rounded
        control.controlSize = .small
      }
      control.sizeToFit()
      control.setFrameOrigin(
        NSPoint(x: width - control.frame.width - 8, y: floor((base - control.frame.height) / 2)))
      available = control.frame.minX - 19
      addSubview(control)
      button = control
    }
    let hint = NSTextField(wrappingLabelWithString: state.hint)
    hint.font = .systemFont(ofSize: 12)
    hint.textColor = .secondaryLabelColor
    let height = ceil(hint.sizeThatFits(NSSize(width: available, height: 60)).height)
    hint.frame = NSRect(
      x: 14, y: max(0, floor((base - height) / 2)), width: available, height: min(base, height))
    addSubview(hint)
  }
  required init?(coder: NSCoder) { fatalError("MenuSummary is built in code") }
}
