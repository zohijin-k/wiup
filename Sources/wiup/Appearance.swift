import SwiftUI

enum WindowTheme: String, CaseIterable {
  case dark, light, system

  init(stored: String?) {
    self = stored.flatMap(Self.init(rawValue:)) ?? .dark
  }

  var title: String {
    switch self {
    case .dark: return "다크 모드"
    case .light: return "라이트 모드"
    case .system: return "시스템 설정 따르기"
    }
  }

  var appearance: NSAppearance? {
    switch self {
    case .dark: return NSAppearance(named: .darkAqua)
    case .light: return NSAppearance(named: .aqua)
    case .system: return nil
    }
  }
}

extension Color {
  static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
    Color(
      nsColor: NSColor(name: nil) { appearance in
        let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        return NSColor(
          srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
          blue: CGFloat(rgb & 255) / 255, alpha: 1)
      })
  }
  static let page = adaptive(0xF3F6F9, 0x111316)
  static let sheet = adaptive(0xFFFFFF, 0x1D2025)
  static let radio = adaptive(0x005FA9, 0x7CB8FB)
  static let signalCore = Color(red: 0.52, green: 0.87, blue: 1)
  static let signalBlue = Color(red: 0.18, green: 0.55, blue: 1)
  static let trace = adaptive(0x333337, 0xD5D8DE)
  static let detail = adaptive(0x565D68, 0xA9ADB5)
  static let muted = adaptive(0x414650, 0xD2D5DA)
  static let good = adaptive(0x137444, 0x5FCA86)
  static let controlBase = adaptive(0xE2E5EA, 0x090A0C)
  static let tabEdge = adaptive(0x767D88, 0x858B96)
  static let selection = adaptive(0xFFFFFF, 0x2F3237)
  static let group = adaptive(0xEDF0F5, 0x262A30)
  static let bright = adaptive(0x1E222A, 0xEDEEF1)
  static let warning = adaptive(0xA63D10, 0xF4BD6A)
}

extension View {
  func paper() -> some View {
    background(Color.sheet, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
  }
}
