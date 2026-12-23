import AppKit
import Combine
import Foundation
import UserNotifications
import WiupCore

@MainActor final class Alerts: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
  static let shared = Alerts()
  private let lastKey = "lastAssistanceEpisode"
  private let requestID = "wiup.assistance"
  private var active: UUID?
  private var pending: UUID?
  private var cleared = false
  var onAction: ((UUID, Remedy.Destination) -> Void)?
  @Published private(set) var authorized = false
  @Published private(set) var disabled = UserDefaults.standard.bool(
    forKey: "incidentAlertsDisabled")
  var enabled: Bool { authorized && !disabled }

  func install() {
    let center = UNUserNotificationCenter.current()
    center.delegate = self
    center.setNotificationCategories(
      Set(
        Remedy.Destination.allCases.map { destination in
          let action = UNNotificationAction(
            identifier: destination.rawValue, title: destination.label,
            options: [.foreground])
          return UNNotificationCategory(
            identifier: destination.rawValue, actions: [action],
            intentIdentifiers: [], options: [])
        }))
    refresh()
  }
  func refresh() {
    UNUserNotificationCenter.current().getNotificationSettings { settings in
      let allowed =
        settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
      Task { @MainActor in self.authorized = allowed }
    }
  }
  func setEnabled(_ value: Bool) {
    if !value {
      disabled = true
      UserDefaults.standard.set(true, forKey: "incidentAlertsDisabled")
      clear()
      return
    }
    request { [weak self] in
      self?.disabled = false
      UserDefaults.standard.set(false, forKey: "incidentAlertsDisabled")
    }
  }
  func clear() {
    active = nil
    guard !cleared, Bundle.main.bundleIdentifier != nil,
      !CommandLine.arguments.contains("--preview")
    else { return }
    cleared = true
    let center = UNUserNotificationCenter.current()
    center.removePendingNotificationRequests(withIdentifiers: [requestID])
    center.removeDeliveredNotifications(withIdentifiers: [requestID])
  }
  func present(_ remedy: Remedy, episode: UUID) {
    guard !disabled else {
      clear()
      return
    }
    active = episode
    cleared = false
    guard pending == nil, UserDefaults.standard.string(forKey: lastKey) != episode.uuidString else {
      return
    }
    pending = episode
    Task {
      defer { pending = nil }
      let center = UNUserNotificationCenter.current()
      let settings = await center.notificationSettings()
      authorized =
        settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
      guard enabled, active == episode else { return }
      let content = UNMutableNotificationContent()
      content.title = remedy.title
      content.body = remedy.instruction
      content.categoryIdentifier = remedy.destination.rawValue
      content.userInfo = ["episode": episode.uuidString]
      content.sound = .default
      do {
        try await center.add(
          UNNotificationRequest(identifier: requestID, content: content, trigger: nil))
        UserDefaults.standard.set(episode.uuidString, forKey: lastKey)
        if active != episode { center.removeDeliveredNotifications(withIdentifiers: [requestID]) }
      } catch {
        // No receipt was saved. A later scheduled observation can retry.
      }
    }
  }
  func test() {
    request {
      let content = UNMutableNotificationContent()
      content.title = "wiup · 테스트 알림"
      content.body = "알림이 잘 도착했어요. 직접 해결해야 할 때 이렇게 방법을 알려 드려요."
      UNUserNotificationCenter.current().add(
        UNNotificationRequest(identifier: "wiup.test", content: content, trigger: nil),
        withCompletionHandler: nil)
    }
  }
  private func request(_ grantedAction: @escaping @MainActor () -> Void) {
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) {
      granted, _ in
      DispatchQueue.main.async {
        self.authorized = granted
        if granted {
          grantedAction()
        } else if let url = URL(
          string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")
        {
          NSWorkspace.shared.open(url)
        }
      }
    }
  }
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler(notification.request.content.sound == nil ? [.banner] : [.banner, .sound])
  }
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let c = response.notification.request.content
    guard
      response.actionIdentifier == UNNotificationDefaultActionIdentifier
        || response.actionIdentifier == c.categoryIdentifier,
      let raw = c.userInfo["episode"] as? String, let id = UUID(uuidString: raw),
      let destination = Remedy.Destination(rawValue: c.categoryIdentifier)
    else {
      completionHandler()
      return
    }
    Task { @MainActor in
      if !self.disabled { self.onAction?(id, destination) }
      completionHandler()
    }
  }
}
