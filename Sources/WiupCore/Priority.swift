import Foundation

public enum Connection: String, Codable, CaseIterable {
  case wifi, wired, hotspot
}

public struct Priority: Equatable {
  public private(set) var order: [Connection]
  public init(_ saved: [Connection]? = nil) {
    let defaults = Connection.allCases
    if let saved, saved.count == defaults.count, Set(saved) == Set(defaults) {
      order = saved
    } else {
      order = defaults
    }
  }
  public var preferred: Connection { order.first(where: { $0 != .wired }) ?? .wifi }
  public var wiredFirst: Bool { order.first == .wired }
  public mutating func move(_ index: Int, by offset: Int) {
    guard order.indices.contains(index), offset == -1 || offset == 1,
      order.indices.contains(index + offset)
    else { return }
    order.swapAt(index, index + offset)
  }
  // Only the two explicitly named Wi-Fi networks may be joined.
  public func rules(mode: Mode, wifi: String, hotspot: String) -> Rules {
    var value = Rules()
    value.mode = mode
    if mode != .monitor {
      value.target = preferred == .wifi ? wifi : hotspot
      value.source = preferred == .wifi ? hotspot : wifi
    }
    return value
  }
}
