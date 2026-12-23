import Foundation
import Testing

@testable import WiupCore

struct SecurityReportTests {
  let key = ReconnectGrant(name: "Office", accessPoint: "02:01:02:03:04:05")!
  let other = ReconnectGrant(name: "Office", accessPoint: "02:01:02:03:04:06")!
  let now = Date()
  func report(
    _ mode: WiFiSecurity, floor: WiFiSecurity? = .wpa3, different: Bool = false,
    permission: Bool = true, login: SecurityReport.Login = .untested
  ) -> SecurityReport {
    var book = PlaceBook()
    book.save(Place(key: key, label: "Desk", personal: true))
    if let floor { book.learnSecurity(floor, key: key) }
    let check = SecurityCheck(
      mode: mode, key: permission ? (different ? other : key) : nil, book: book)
    return SecurityReport(check: check, sampledAt: now, login: login, needsAccess: !permission)
  }
  @Test func downgradeNamesBothMeasurements() {
    let r = report(.wpa2)
    #expect(r.finding.contains("WPA3") && r.finding.contains("WPA2"))
    #expect(r.check.warning == .securityChanged && r.limited)
    #expect(r.action == .settings)
  }
  @Test func noBaselineFromAnotherRadioOrOldProfile() {
    let r = report(.wpa2, different: true)
    #expect(r.check.baseline == nil && r.check.differentRadio)
    #expect(r.limited && r.check.warning == nil)
    let old = report(.wpa2, floor: nil)
    #expect(old.check.baseline == nil && old.finding.contains("기준이 없어요"))
  }
  @Test func noFalseAssuranceOrSensitiveIdentifiers() {
    for mode in WiFiSecurity.allCases {
      let r = report(mode)
      for text in [r.finding, r.limits, r.advice, r.baseline, r.radio] {
        #expect(!text.contains("안전해요"))
        #expect(!text.contains(key.id))
      }
      #expect(r.limits.contains("운영자") && r.limits.contains("DNS") && r.limits.contains("로그인"))
    }
  }
  @Test func unencryptedNetworkTakesPriorityOverPortalAndPermission() {
    for status in [SecurityReport.Login.repeated, .expected, .suspected] {
      let r = report(.open, permission: false, login: status)
      #expect(r.limited && r.action == .settings)
      #expect(r.check.warning == .openNetwork)
      #expect(r.finding.contains("암호화"))
    }
  }
  @Test func theReportDoesNotGrantNewPermissions() {
    let r = report(.wpa3, permission: false)
    #expect(!r.check.identified && r.check.baseline == nil)
    #expect(r.limited && r.action == .access)
    #expect(report(.unknown, permission: false).action == .settings)
    #expect(!report(.wpa3).limited)
    #expect(report(.wpa3, login: .suspected).limited)
    #expect(report(.wpa3, login: .repeated).limited)
  }
  @Test func distinguishSkippedFailedAndCompletedLoginChecks() {
    typealias Status = SecurityReport.Login
    #expect(Status(enabled: false, evidence: .intercepted, repeated: true) == .disabled)
    #expect(Status(enabled: true, evidence: nil, repeated: false) == .untested)
    #expect(Status(enabled: true, evidence: .unknown, repeated: false) == .inconclusive)
    #expect(Status(enabled: true, evidence: .clear, repeated: false) == .expected)
    #expect(Status(enabled: true, evidence: .intercepted, repeated: false) == .suspected)
    #expect(Status(enabled: true, evidence: .unknown, repeated: true) == .repeated)
  }
  @Test func staleAndFutureReadingsAreNotFactsAboutTheCurrentConnection() {
    #expect(SecurityReport.isFresh(now, at: now.addingTimeInterval(90)))
    #expect(!SecurityReport.isFresh(now, at: now.addingTimeInterval(91)))
    #expect(!SecurityReport.isFresh(now, at: now.addingTimeInterval(-1)))
  }
}
