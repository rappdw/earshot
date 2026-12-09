import Foundation
import Testing
import EarshotCore

struct SetupFormTests {
    private let info = ConnectionInfo(label: "alex", apiVersion: nil, hasWhoami: true)

    private func form(_ mode: SetupMode = .firstRun, platform: AppPlatform = .iPhone,
                      address: String? = nil, hasToken: Bool = false) -> SetupForm {
        SetupForm(mode: mode, platform: platform, storedAddress: address, hasStoredToken: hasToken)
    }

    private func accepted(_ f: inout SetupForm) throws -> SetupCheckRequest {
        let requestopt = f.beginCheck()
        let request = try #require(requestopt)
        f.finishCheck(request, result: .success(info))
        return request
    }

    private func filled(_ mode: SetupMode = .firstRun, platform: AppPlatform = .iPhone, hasToken: Bool = false) -> SetupForm {
        var f = form(mode, platform: platform, hasToken: hasToken)
        f.addressText = "https://earmark.example.invalid"
        f.tokenText = TestEnv.tokenText
        return f
    }

    @Test func cannotSaveBeforeCheck() {
        let f = filled()
        #expect(!f.canSave)
        #expect(f.readyToSave == nil)
        #expect(f.acceptedText == nil)
    }

    @Test func acceptedEnablesSave() throws {
        var f = filled()
        let request = try accepted(&f)
        #expect(f.canSave)
        #expect(f.readyToSave == request)
        #expect(f.acceptedText == SetupForm.acceptedMessage)
        #expect(request.endpoint == TestEnv.endpoint)
        #expect(request.token == .entered(TestEnv.token))
    }

    @Test func editingAfterCheckDisablesSave() throws {
        var f = filled()
        _ = try accepted(&f)
        f.addressText = "https://earmark.example.invalid/x"
        #expect(!f.canSave)
        #expect(f.status == .editing)
        #expect(f.acceptedText == nil)

        var g = filled()
        _ = try accepted(&g)
        g.tokenText = "another-token-0002"
        #expect(!g.canSave)
        #expect(g.status == .editing)
    }

    @Test func sameTextKeepsCheck() throws {
        var f = filled()
        _ = try accepted(&f)
        let generation = f.generation
        f.addressText = "https://earmark.example.invalid"
        f.tokenText = TestEnv.tokenText
        #expect(f.canSave)
        #expect(f.generation == generation)
    }

    @Test func staleResultIgnored() throws {
        var f = filled()
        let requestopt = f.beginCheck()
        let request = try #require(requestopt)
        f.addressText = "https://other.example.invalid"
        f.finishCheck(request, result: .success(info))
        #expect(f.status == .editing)
        #expect(!f.canSave)
        // A new check of the new text is not satisfied by the old answer either.
        let secondopt = f.beginCheck()
        let second = try #require(secondopt)
        #expect(second != request)
        f.finishCheck(request, result: .success(info))
        #expect(f.status == .checking(second))
        #expect(!f.canSave)
    }

    @Test func failedCheckKeepsSaveDisabled() throws {
        var f = filled()
        let requestopt = f.beginCheck()
        let request = try #require(requestopt)
        f.finishCheck(request, result: .failure(.connection(.tokenRejected)))
        #expect(!f.canSave)
        #expect(f.message == ConnectionFailure.tokenRejected.message)
    }

    @Test func cancelReturnsToEditing() throws {
        var f = filled()
        let requestopt = f.beginCheck()
        let request = try #require(requestopt)
        #expect(!f.canCheck)
        f.cancelCheck(request)
        #expect(f.status == .editing)
        #expect(f.canCheck)
    }

    @Test(arguments: ConnectionFailureCases.all)
    func eachFailureShowsItsMessage(_ failure: ConnectionFailure) throws {
        var f = filled()
        let requestopt = f.beginCheck()
        let request = try #require(requestopt)
        f.finishCheck(request, result: .failure(.connection(failure)))
        #expect(f.message == failure.message)
    }

    @Test(arguments: ServerAddressProblemCases.refused)
    func addressProblemsNeedNoRequest(_ pair: ServerAddressProblemCases.Pair) {
        var f = filled()
        f.addressText = pair.text
        let fBegan = f.beginCheck()
        #expect(fBegan == nil)
        #expect(f.status == .failed(.address(pair.problem)))
        #expect(f.message == pair.problem.message)
    }

    @Test func tokenProblems() {
        for text in ["", "   "] {
            var f = filled()
            f.tokenText = text
            let fBegan = f.beginCheck()
        #expect(fBegan == nil)
            #expect(f.status == .failed(.token(.empty)))
            #expect(f.message == "Enter the token from the operator.")
        }
        for text in ["tok en", "t\u{f6}ken"] {
            var f = filled()
            f.tokenText = text
            let fBegan = f.beginCheck()
        #expect(fBegan == nil)
            #expect(f.status == .failed(.token(.invalid)))
        }
    }

    @Test func addressCheckedBeforeToken() {
        var f = form()
        let fBegan = f.beginCheck()
        #expect(fBegan == nil)
        #expect(f.status == .failed(.address(.empty)))
    }

    @Test func changeServerBlankTokenUsesStored() throws {
        var f = form(.changeServer, address: "https://earmark.example.invalid", hasToken: true)
        #expect(f.isTokenOptional)
        let requestopt = f.beginCheck()
        let request = try #require(requestopt)
        #expect(request.token == .stored)
        var first = form(.firstRun, address: "https://earmark.example.invalid", hasToken: true)
        #expect(!first.isTokenOptional)
        let firstBegan = first.beginCheck()
        #expect(firstBegan == nil)
        #expect(first.status == .failed(.token(.empty)))
        var noStored = form(.changeServer, address: "https://earmark.example.invalid", hasToken: false)
        let noStoredBegan = noStored.beginCheck()
        #expect(noStoredBegan == nil)
        #expect(noStored.status == .failed(.token(.empty)))
    }

    @Test func replaceTokenKeepsStoredAddress() throws {
        let f = form(.replaceToken, address: "https://earmark.example.invalid", hasToken: true)
        #expect(!f.isAddressEditable)
        #expect(f.addressText == "https://earmark.example.invalid")
        #expect(form(.replaceToken, address: nil).isAddressEditable)
        #expect(form(.firstRun, address: "https://earmark.example.invalid").isAddressEditable)
        #expect(form(.changeServer, address: "https://earmark.example.invalid").isAddressEditable)
    }

    @Test func macFirstRunNeedsMeetingsFolder() throws {
        var f = filled(.firstRun, platform: .mac)
        #expect(f.needsMeetingsFolder)
        _ = try accepted(&f)
        #expect(!f.canSave)
        f.chooseMeetingsFolder(path: "~/Notes/meetings", bookmark: Data([1, 2, 3]))
        #expect(f.canSave)
        #expect(f.meetingsFolderPath == "~/Notes/meetings")
        #expect(f.meetingsFolderBookmark == Data([1, 2, 3]))
        // Choosing a folder does not undo the check.
        #expect(f.status != .editing)

        #expect(!filled(.firstRun, platform: .iPhone).needsMeetingsFolder)
        #expect(!filled(.replaceToken, platform: .mac).needsMeetingsFolder)
        #expect(!filled(.changeServer, platform: .mac).needsMeetingsFolder)
        var other = filled(.replaceToken, platform: .mac)
        _ = try accepted(&other)
        #expect(other.canSave)
    }

    @Test func folderFailureShowsMessageAndFolderChoiceClearsIt() throws {
        var f = filled(.firstRun, platform: .mac)
        f.meetingsFolderFailed(.meetingsFolderNotWritable)
        #expect(f.message == "SoundMargin cannot write to this folder. Choose another one.")
        f.chooseMeetingsFolder(path: "~/x", bookmark: Data([1]))
        #expect(f.message == nil)
    }

    @Test func saveFailureKeepsCheck() throws {
        var f = filled()
        _ = try accepted(&f)
        f.saveFailed(.keychain(TokenStoreError(operation: .save, status: -34018)))
        #expect(f.canSave)
        #expect(f.acceptedText == nil)
        let message = try #require(f.message)
        #expect(message.contains("(error -34018)"))
        #expect(message.contains("TestFlight"))
        f.tokenText += "x"
        #expect(f.message == nil)
    }

    @Test func didSaveClearsTokenWithoutInvalidating() throws {
        var f = filled()
        _ = try accepted(&f)
        f.didSave()
        #expect(f.tokenText == "")
        #expect(f.canSave)
    }

    @Test func descriptionRedactsToken() throws {
        var f = filled()
        _ = try accepted(&f)
        var dumped = ""
        dump(f, to: &dumped)
        for text in ["\(f)", String(reflecting: f), dumped, f.description] {
            #expect(!text.contains(TestEnv.tokenText))
        }
        #expect(f.description
            == "SetupForm(mode: firstRun, address: https://earmark.example.invalid, token: [redacted], status: accepted)")
        #expect(form().description.contains("token: [empty]"))
        #expect(dumped.contains("[redacted]"))
    }
}

enum ConnectionFailureCases {
    static let all: [ConnectionFailure] = [.cannotReach, .tlsFailure, .notEarmark, .unavailable(status: 503), .tokenRejected]
}

enum ServerAddressProblemCases {
    struct Pair: Sendable, CustomTestStringConvertible {
        let text: String
        let problem: ServerAddressProblem
        var testDescription: String { "\(problem)" }
    }

    static let refused: [Pair] = [
        Pair(text: "", problem: .empty),
        Pair(text: "   ", problem: .empty),
        Pair(text: "http://earmark.example.invalid", problem: .notHTTPS),
        Pair(text: "earmark.example.invalid", problem: .notHTTPS),
        Pair(text: "https://", problem: .noHost),
        Pair(text: "https://alex:pw@earmark.example.invalid", problem: .hasCredentials),
        Pair(text: "https://earmark.example.invalid/?a=b", problem: .hasQueryOrFragment),
        Pair(text: "https://earmark.example.invalid/#x", problem: .hasQueryOrFragment),
    ]
}
