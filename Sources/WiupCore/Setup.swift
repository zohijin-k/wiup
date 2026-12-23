import Foundation

/// A recommendation is a preview, not a grant. Never replace an existing grant
/// or override a two-network rule because a new place was discovered.
public struct Setup: Equatable, Sendable {
  public enum Choice: Sendable { case keep, watch, reconnect }
  public let key: ReconnectGrant
  public let choice: Choice
  public let personal: Bool
  public let reason: String
  public var action: String {
    switch choice {
    case .reconnect: return "등록하고 자동 복구 켜기"
    case .watch: return "관측만 등록"
    case .keep: return "기존 설정으로 등록"
    }
  }
  public init?(
    key: ReconnectGrant?, personal: Bool, wired: Bool?, sample: Sample?, rules: Rules,
    book: PlaceBook, grant: ReconnectGrant?, loginPending: Bool
  ) {
    guard let key, let sample, sample.active, book.items.count < 24,
      !book.items.contains(where: { $0.id == key.id })
    else { return nil }
    self.key = key
    self.personal = personal
    if book.items.contains(where: { $0.key.name == key.name })
      || !book.usesDefault(key, name: key.name) || !personal || loginPending
    {
      choice = .watch
      reason =
        loginPending
        ? "로그인이 필요할 수 있어요. 이곳에서는 품질만 기록해요."
        : !personal ? "개인용 보호망으로 확인되지 않아 품질만 기록해요." : "같은 이름의 다른 접속 지점이 있어 여기서는 품질만 기록해요."
    } else if rules.mode == .preview || (rules.mode == .automatic && rules.source == key.name)
      || grant == key
    {
      choice = .keep
      reason =
        rules.mode == .preview
        ? "모의 실행을 유지하고 품질을 기록해요."
        : rules.mode == .automatic && rules.source == key.name
          ? "이미 설정한 우선 Wi-Fi로의 전환을 유지해요." : "이미 허용한 자동 복구를 유지해요."
    } else if grant != nil || wired != false || sample.health != .healthy || sample.local == nil
      || !(-70 ... -1).contains(sample.dbm ?? 0)
    {
      choice = .keep
      reason =
        grant != nil ? "다른 곳에 허용한 자동 복구는 그대로 두고 이곳의 품질을 기록해요." : "지금은 자동 복구 조건에 맞지 않아 기본 설정을 유지해요."
    } else {
      choice = .reconnect
      reason = "신호와 응답이 좋아요. 공유기와 인터넷이 모두 3회 연속 응답하지 않으면 이 Mac만 다시 연결해 봐요."
    }
  }

  public func registration(in book: PlaceBook, current: ReconnectGrant?, verified: ReconnectGrant?)
    -> PlaceBook?
  {
    guard current == key, book[key] == nil, choice != .reconnect || verified == key else {
      return nil
    }
    var result = book
    var p = Place(key: key, label: key.name, personal: personal)
    if choice == .watch { p.configure(.observe) }
    guard result.save(p) else { return nil }
    return result
  }
}
