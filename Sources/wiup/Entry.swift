import AppKit
import Darwin
import SwiftUI
import UserNotifications
import WiupCore

@main @MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private let model = Model()
  private var item: NSStatusItem!
  private lazy var window = Self.makeWindow(model: model, theme: theme, frameName: "wiup.Main")
  private lazy var quickMenu = QuickMenu(model: model, theme: theme) { [weak self] command in
    self?.performQuickCommand(command)
  }
  private static let themeKey = "windowTheme"
  private var theme = WindowTheme(
    stored: UserDefaults.standard.string(forKey: AppDelegate.themeKey))
  static func main() {
    // A closed pipe must fail the write, not terminate the menu bar agent.
    Darwin.signal(SIGPIPE, SIG_IGN)
    if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--iconset" {
      do { try WiupSymbol.writeIconSet(URL(fileURLWithPath: CommandLine.arguments[2])) } catch {
        print(error)
        exit(1)
      }
      return
    }
    if CommandLine.arguments.contains("--check-quality") {
      guard let (device, _) = MacAdapter().homeRoute() else {
        print("No Wi-Fi route")
        exit(1)
      }
      let q = QualityProbe.measure(device: device, tcpReached: false)
      print(
        "sent", q.echoes?.sent ?? 0, "received", q.echoes?.received ?? 0, "jitter_ms",
        q.echoes?.jitter ?? -1, "lookup_ms", q.lookupMS ?? -1)
      return
    }
    if CommandLine.arguments.contains("--check-router") {
      do {
        let first = try HomeClient.checkCurrent()
        Thread.sleep(forTimeInterval: 3)
        let next = try HomeClient.checkCurrent()
        let rates = HomeTraffic(next, previous: first)
        print(
          "WAN", next.connected == true, "WAN counters", rates.internet != nil, "Mac counters",
          rates.mac != nil)
      } catch {
        print("Router unavailable", error)
        exit(1)
      }
      return
    }
    if CommandLine.arguments.contains("--check") {
      let reading = MacAdapter().measure()
      let s = reading.link.sample
      print(
        "band=\(reading.band) channel=\(reading.channel) rssi=\(s.dbm ?? 0) local_ms=\(s.local ?? -1) internet_ms=\(s.remote ?? -1) status=\(s.health.rawValue)"
      )
      return
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    if CommandLine.arguments.contains("--preview") {
      Preview.render()
      return
    }
    if CommandLine.arguments.contains("--alert-status") {
      let disabled = Alerts.shared.disabled
      UNUserNotificationCenter.current().getNotificationSettings { settings in
        let status: String
        switch settings.authorizationStatus {
        case .notDetermined: status = "undecided"
        case .denied: status = "denied"
        case .authorized: status = "allowed"
        case .provisional: status = "provisional"
        default: status = "unknown"
        }
        print(
          "authorization", status, "disabled", disabled, "banners", settings.alertStyle != .none)
        exit(0)
      }
      RunLoop.main.run()
      return
    }
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    let alerts = Alerts.shared
    alerts.onAction = { [weak self] episode, destination in
      guard let self else { return }
      self.model.clock = Date()
      guard self.model.alertEpisode == episode,
        self.model.remedy?.destination == destination
      else {
        self.show(0)
        return
      }
      self.performQuickCommand(.resolve(destination))
    }
    alerts.install()
    if CommandLine.arguments.contains("--request-alerts"), !alerts.disabled {
      Task {
        let center = UNUserNotificationCenter.current()
        if await center.notificationSettings().authorizationStatus == .notDetermined {
          _ = try? await center.requestAuthorization(options: [.alert, .sound])
          alerts.refresh()
        }
      }
    }
    item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.autosaveName = "WAVI"  // Preserve the position chosen in 0.2.
    item.button?.imagePosition = .imageOnly
    item.menu = quickMenu.menu
    model.motion.onFrame = { [weak self] in self?.displayFrame() }
    model.redraw = { [weak self] in self?.refresh() }
    refresh()
    model.start()
    // Normal launches, including login, leave the desktop untouched.
    if CommandLine.arguments.contains("--settings") { show(2) }
  }

  static func makeWindow(model: Model, theme: WindowTheme, frameName: String) -> NSWindow {
    let controller = NSHostingController(rootView: Panel(model: model))
    controller.safeAreaRegions = []
    controller.sizingOptions = []
    let window = NSWindow(contentViewController: controller)
    window.appearance = theme.appearance
    window.title = "wiup"
    window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.isReleasedWhenClosed = false
    window.isRestorable = false
    window.isMovableByWindowBackground = true
    window.contentMinSize = NSSize(width: 640, height: 450)
    window.setContentSize(Panel.defaultSize)
    if !window.setFrameUsingName(frameName) { window.center() }
    window.setFrameAutosaveName(frameName)
    return window
  }

  private func displayFrame() {
    item.button?.image = WiupSymbol.image(model.motion.state, y: model.motion.y)
  }
  func refresh() {
    let state = model.indicator
    model.motion.update(state)
    displayFrame()
    let summary = "wiup · " + model.menuTitle + "\n" + model.nextStep
    item.button?.setAccessibilityLabel(summary)
    quickMenu.refreshIfOpen()
  }
  private func performQuickCommand(_ command: QuickCommand) {
    switch command {
    case .security:
      guard model.canShowSecurity else { return }
      show(0)
      model.showingSecurity = true
    case .monitor: show(0)
    case .settings: show(2)
    case .history: show(1)
    case .places:
      show(0)
      if model.comparison == nil && !model.showingHome { model.showingPlaces = true }
    case .home:
      show(0)
      if model.comparison == nil && !model.showingPlaces { model.showingHome = true }
    case .compare:
      show(0)
      if model.comparison == nil { model.compareSignals() }
    case .resolve(let destination):
      if destination != .wifi { show(0) }
      model.resolve(destination)
    case .test: Alerts.shared.test()
    case .resetSize: resetSize()
    case .login: login()
    case .quit: if !model.switching { NSApp.terminate(nil) }
    case .theme(let choice):
      theme = choice
      UserDefaults.standard.set(choice.rawValue, forKey: Self.themeKey)
      window.appearance = theme.appearance
    }
  }
  private func resetSize() {
    guard !window.styleMask.contains(.fullScreen) else { return }
    window.setContentSize(Panel.defaultSize)
    window.center()
    if window.isMiniaturized { window.deminiaturize(nil) }
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }
  private func login() {
    model.setLogin(!model.login)
    if !model.loginHint.isEmpty { show(2) }
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    show(0)
    return true
  }
  func show(_ page: Int) {
    if window.isMiniaturized { window.deminiaturize(nil) }
    model.clock = Date()
    model.page = page
    model.refreshMissingName()
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    model.switching ? .terminateCancel : .terminateNow
  }
}
