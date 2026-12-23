import Foundation
import Testing

@testable import WiupCore

private func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: 1_000_000 + seconds) }

@Test func activityCheckProtectsCallsAndTransfers() {
  let start = ByteCount(1000, 1000)
  let still = ByteCount(1000 + 65535, 1000 + 65535)
  let sending = ByteCount(1000, 1000 + 65536)
  func check(online: Bool = true, audio: Bool? = false, _ after: ByteCount?) -> ActivityHold? {
    ActivityHold.check(online: online, audio: audio, before: start, after: after)
  }
  #expect(check(still) == nil)
  #expect(check(audio: true, still) == .audio)
  #expect(check(audio: true, sending) == .audio)
  #expect(check(sending) == .transfer)
  #expect(check(ByteCount(1000 + 65536, 1000)) == .transfer)
  // Reset or missing readings cannot prove that the Mac is idle.
  #expect(check(ByteCount(0, 1000)) == .unknown && check(nil) == .unknown)
  #expect(check(audio: nil, still) == .unknown)
  #expect(ActivityHold.check(online: true, audio: false, before: nil, after: still) == .unknown)
  // During an outage audio cannot block recovery, but a local transfer still does.
  #expect(check(online: false, audio: true, still) == nil)
  #expect(check(online: false, audio: nil, still) == nil)
  #expect(check(online: false, sending) == .transfer)
}
@Test func oneCallCountsOnce() {
  var history = HoldHistory()
  for i in 0..<40 { history.record(.audio, at: at(Double(i) * 90)) }
  #expect(history.count(.audio, now: at(3600)) == 1)
  // A brief transfer in between does not split the call.
  history.record(.transfer, at: at(3600))
  history.record(.audio, at: at(3690))
  #expect(history.count(.audio, now: at(3690)) == 1)
  #expect(history.count(.transfer, now: at(3690)) == 1)
  history.record(.audio, at: at(3690 + 301))
  #expect(history.count(.audio, now: at(4000)) == 2)
  #expect(history.summary(now: at(4000)) == "오디오 사용 2회  ·  데이터 전송 1회")
}
@Test func holdHistoryIsBoundedAndSurvivesStorage() throws {
  var history = HoldHistory()
  #expect(history.summary(now: at(0)) == nil)
  history.record(.unknown, at: at(0))
  #expect(history.count(.unknown, now: at(30 * 86400 - 1)) == 1)
  #expect(history.summary(now: at(30 * 86400)) == nil)
  history.record(.audio, at: at(31 * 86400))
  #expect(history.occasions.count == 1)
  for i in 0..<600 { history.record(.transfer, at: at(31 * 86400 + Double(i) * 400)) }
  #expect(history.occasions.count == 500)
  let copy = try JSONDecoder().decode(HoldHistory.self, from: JSONEncoder().encode(history))
  #expect(copy == history)
}
