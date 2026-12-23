import Foundation
import Testing

@testable import WiupCore

struct SecurityTests {
  private let key = ReconnectGrant(name: "Office", accessPoint: "02:01:02:03:04:05")!
  private let other = ReconnectGrant(name: "Office", accessPoint: "02:01:02:03:04:06")!
  private var registered: PlaceBook {
    var b = PlaceBook()
    b.save(Place(key: key, label: "Desk", personal: true))
    return b
  }
  @Test func noCredentialsOrIdentityDoesNotAuthorizeChanges() {
    for mode in WiFiSecurity.allCases {
      let missing = SecurityCheck(mode: mode, key: nil, book: registered)
      #expect(!missing.permitsChange)
      let result = SecurityCheck(mode: mode, key: key, book: PlaceBook())
      #expect(result.permitsChange == [.wpa2, .wpa3, .transition].contains(mode))
      if mode == .open {
        #expect(result.warning == .openNetwork)
      } else if mode == .legacy {
        #expect(result.warning == .weakEncryption)
      } else {
        #expect(result.warning == nil)
      }
    }
  }
  @Test func downgradeDoesNotRewriteReference() throws {
    var book = registered
    book.learnSecurity(.wpa2, key: key)
    book.learnSecurity(.wpa3, key: key)
    for mode in [
      WiFiSecurity.wpa2, .transition, .open, .legacy, .unknown, .enterprise, .enhancedOpen,
    ] {
      book.learnSecurity(mode, key: key)
      let check = SecurityCheck(mode: mode, key: key, book: book)
      #expect(!check.permitsChange)
      if mode == .transition || mode == .wpa2 { #expect(check.warning == .securityChanged) }
    }
    #expect(book[key]?.securityFloor == .wpa3)
    book.clearHistory()
    let stored = try JSONDecoder().decode(PlaceBook.self, from: JSONEncoder().encode(book))
    #expect(stored[key]?.securityFloor == .wpa3)
    #expect(SecurityCheck(mode: .wpa3, key: key, book: stored).permitsChange)
    book.remove(key)
    #expect(book[key] == nil)
  }
  @Test func unknownRadioIsNeitherTrustedNorCalledMalicious() {
    var book = registered
    book.learnSecurity(.wpa3, key: other)
    let check = SecurityCheck(mode: .wpa3, key: other, book: book)
    #expect(check.differentRadio && check.warning == nil)
    #expect(!check.permitsChange && book[other] == nil && book[key]?.securityFloor == nil)
    #expect(SecurityCheck(mode: .open, key: other, book: book).warning == .openNetwork)
    let s = Sample(dbm: -42, local: 2, remote: 8)
    let setup = Setup(
      key: other, personal: true, wired: false, sample: s, rules: Rules(), book: book, grant: nil,
      loginPending: false)
    #expect(setup?.choice == .watch)
  }
  @Test func unregisteredAndNonPersonalNetworksNeverLearnAPrivateBaseline() {
    var book = PlaceBook()
    book.save(Place(key: key, label: "Guest", personal: false))
    book.learnSecurity(.wpa2, key: key)
    book.learnSecurity(.wpa3, key: other)
    #expect(book.items.count == 1 && book[key]?.securityFloor == nil)
    #expect(!SecurityCheck(mode: .wpa2, key: key, book: book).permitsChange)
  }
  @Test func migrationDoesNotInventSecurity() throws {
    let data = try JSONEncoder().encode(registered)
    #expect(!String(decoding: data, as: UTF8.self).contains("securityFloor"))
    var restored = try JSONDecoder().decode(PlaceBook.self, from: data)
    #expect(restored[key]?.securityFloor == nil)
    restored.learnSecurity(.transition, key: key)
    #expect(SecurityCheck(mode: .wpa2, key: key, book: restored).permitsChange)
    #expect(SecurityCheck(mode: .wpa3, key: key, book: restored).permitsChange)
  }
  @Test func oneNoticePerContinuousEpisode() throws {
    var state = SecurityNotice()
    let alert = SecurityCheck(mode: .open, key: key, book: PlaceBook())
    state.update(alert, key: key)
    let first = try #require(state.episode)
    state.update(alert, key: key)
    #expect(state.episode == first)
    state.update(alert, key: other)
    #expect(state.episode != first)
    state.update(nil, key: nil)
    #expect(state.episode == nil && state.warning == nil)
    state.update(alert, key: nil)
    #expect(state.episode != nil)
  }
  @Test func fastResponseCannotHideSecurityWarning() {
    let s = Sample(dbm: -40, local: 2, remote: 5)
    for risk in [Remedy.openNetwork, .weakEncryption, .securityChanged] {
      let status = QuickStatus(
        Monitor([s]), manual: s, checking: true, remedy: risk, experience: .variation)
      #expect(status.title == risk.title && status.indicator == .degraded)
      #expect(status.action == .resolve(.wifi))
      #expect(!status.hint.contains(key.name))
    }
  }
}
