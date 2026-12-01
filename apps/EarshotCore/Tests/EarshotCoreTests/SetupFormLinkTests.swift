import Foundation
import Testing
import EarshotCore

struct SetupFormLinkTests {
    private let info = ConnectionInfo(label: "alex", apiVersion: nil, hasWhoami: true)
    private let linked = EarmarkEndpoint(string: "https://earmark.example.invalid/earmark")!

    private func form(_ mode: SetupMode = .firstRun, address: String? = nil, hasToken: Bool = false) -> SetupForm {
        SetupForm(mode: mode, platform: .iPhone, storedAddress: address, hasStoredToken: hasToken)
    }

    @Test func fillSetsNormalizedAddress() {
        var f = form()
        let tookF = f.fillAddressFromLink(linked)
        #expect(tookF)
        #expect(f.addressText == "https://earmark.example.invalid/earmark")
        #expect(f.linkedAddressText == "https://earmark.example.invalid/earmark")
        #expect(f.linkNoticeText == SetupForm.linkNotice)
    }

    @Test func fillUndoesACheck() throws {
        var f = form()
        f.addressText = "https://earmark.example.invalid"
        f.tokenText = TestEnv.tokenText
        let requestOrNil = f.beginCheck()
        let request = try #require(requestOrNil)
        f.finishCheck(request, result: .success(info))
        #expect(f.canSave)
        let before = f.generation
        let tookF = f.fillAddressFromLink(linked)
        #expect(tookF)
        #expect(f.generation == before + 1)
        #expect(!f.canSave)
        #expect(f.readyToSave == nil)
    }

    @Test func fillKeepsTokenText() {
        var f = form()
        f.tokenText = TestEnv.tokenText
        let tookF = f.fillAddressFromLink(linked)
        #expect(tookF)
        #expect(f.tokenText == TestEnv.tokenText)
    }

    @Test func fillRefusedOutsideFirstRun() {
        var replace = form(.replaceToken, address: "https://stored.example.invalid", hasToken: true)
        let tookReplace = replace.fillAddressFromLink(linked)
        #expect(!tookReplace)
        #expect(replace.addressText == "https://stored.example.invalid")
        #expect(replace.linkedAddressText == nil)
        #expect(replace.linkNoticeText == nil)
        var change = form(.changeServer, address: "https://stored.example.invalid", hasToken: true)
        let tookChange = change.fillAddressFromLink(linked)
        #expect(!tookChange)
        #expect(change.addressText == "https://stored.example.invalid")
        #expect(change.linkedAddressText == nil)
    }

    @Test func noticeShowsUntilAddressIsEdited() {
        var f = form()
        #expect(f.linkNoticeText == nil)
        _ = f.fillAddressFromLink(linked)
        #expect(f.linkNoticeText == SetupForm.linkNotice)
        f.addressText = "https://other.example.invalid"
        #expect(f.linkNoticeText == nil)
        f.addressText = "https://earmark.example.invalid/earmark"
        #expect(f.linkNoticeText == SetupForm.linkNotice)
    }

    @Test func fillNeverStartsACheck() {
        var f = form()
        f.tokenText = TestEnv.tokenText
        _ = f.fillAddressFromLink(linked)
        #expect(f.status == .editing)
        #expect(f.readyToSave == nil)
        #expect(f.canCheck)
    }

    @Test func descriptionIsUnchangedByALink() {
        var f = form()
        f.tokenText = TestEnv.tokenText
        _ = f.fillAddressFromLink(linked)
        #expect(!f.description.contains(TestEnv.tokenText))
        #expect(!f.description.contains("setup link"))
    }
}
