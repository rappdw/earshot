import Foundation
import Testing
import EarshotCore

struct EarshotSettingsTests {
    private func read(_ json: String) -> EarshotSettings { EarshotSettings.decode(Data(json.utf8)) }

    @Test func defaults() {
        let s = EarshotSettings()
        #expect(s.userName == "")
        #expect(s.glossary == "")
        #expect(s.language == nil)
        #expect(s.defaultContext == .business)
        #expect(s.audioRetentionDays == 14)
        #expect(EarshotSettings.defaultRetentionDays == 14)
    }

    @Test func roundTrips() {
        let full = EarshotSettings(userName: "Alex", glossary: "earmark, whisper", language: "en",
                                   defaultContext: .personal, audioRetentionDays: 30)
        #expect(EarshotSettings.decode(full.encoded()) == full)
        let bare = EarshotSettings(language: nil, defaultContext: nil)
        #expect(EarshotSettings.decode(bare.encoded()) == bare)
        #expect(EarshotSettings.decode(bare.encoded()).defaultContext == nil)
    }

    @Test func encodedKeys() throws {
        let object = try #require(JSONSerialization.jsonObject(
            with: EarshotSettings(language: nil, defaultContext: nil).encoded()) as? [String: Any])
        #expect(Set(object.keys) == ["audio_retention_days", "default_context", "glossary",
                                     "language", "user_name"])
        #expect(object["language"] is NSNull)
        #expect(object["default_context"] is NSNull)
    }

    @Test(arguments: [("EN ", "en"), ("yue", "yue"), ("", nil), ("  ", nil)] as [(String, String?)])
    func languageValidated(_ input: String, _ expected: String?) throws {
        let s = try EarshotSettings(language: input).validated()
        #expect(s.language == expected)
    }

    @Test(arguments: ["english", "xx", "e n"])
    func unknownLanguage(_ input: String) {
        #expect(throws: SettingsProblem.unknownLanguage(input)) {
            try EarshotSettings(language: input).validated()
        }
    }

    @Test func everyContractCodeValidates() throws {
        let codes = try ContractExamples.languageCodes()
        #expect(codes.count == 100)
        for code in codes {
            #expect(try EarshotSettings(language: code.uppercased()).validated().language == code)
        }
    }

    @Test func retentionRange() throws {
        #expect(try EarshotSettings(audioRetentionDays: 0).validated().audioRetentionDays == 0)
        #expect(try EarshotSettings(audioRetentionDays: 3650).validated().audioRetentionDays == 3650)
        #expect(throws: SettingsProblem.retentionDaysOutOfRange(-1)) {
            try EarshotSettings(audioRetentionDays: -1).validated()
        }
        #expect(throws: SettingsProblem.retentionDaysOutOfRange(3651)) {
            try EarshotSettings(audioRetentionDays: 3651).validated()
        }
    }

    @Test func languageCheckedBeforeDays() {
        #expect(throws: SettingsProblem.unknownLanguage("xx")) {
            try EarshotSettings(language: "xx", audioRetentionDays: -1).validated()
        }
    }

    @Test func nameStripped() throws {
        let s = try EarshotSettings(userName: "  Alex\n", glossary: "  a, b  ").validated()
        #expect(s.userName == "Alex")
        #expect(s.glossary == "  a, b  ")
    }

    @Test func lenientRead() {
        let d = EarshotSettings()
        #expect(EarshotSettings.decode(nil) == d)
        #expect(read("not json") == d)
        #expect(read("[1]") == d)
        #expect(read("{}") == d)
        #expect(read("{\"default_context\": null}").defaultContext == nil)
        #expect(read("{\"default_context\": \"moon\"}").defaultContext == .business)
        #expect(read("{\"default_context\": \"personal\"}").defaultContext == .personal)
        #expect(read("{\"language\": \"xx\"}").language == nil)
        #expect(read("{\"language\": \"EN\"}").language == "en")
        #expect(read("{\"audio_retention_days\": -5}").audioRetentionDays == 0)
        #expect(read("{\"audio_retention_days\": 99999}").audioRetentionDays == 3650)
        #expect(read("{\"audio_retention_days\": \"30\"}").audioRetentionDays == 14)
        #expect(read("{\"user_name\": 5}").userName == "")
        #expect(read("{\"user_name\": \"Alex\", \"extra\": true}") == EarshotSettings(userName: "Alex"))
    }

    @Test func preferenceKeys() {
        #expect(PreferenceKey.all == ["earshot.server-url", "earshot.settings",
                                      "earshot.meetings-folder-bookmark"])
        #expect(Set(PreferenceKey.all).count == 3)
        for key in PreferenceKey.all { #expect(!key.lowercased().contains("token")) }
    }

    @Test func problemMessages() {
        #expect(SettingsProblem.unknownLanguage("zz").message
                == "Choose a language from the list, or leave it empty to detect it.")
        #expect(!SettingsProblem.unknownLanguage("zz").message.contains("zz"))
        #expect(SettingsProblem.retentionDaysOutOfRange(5).message
                == "Keep audio for 0 to 3650 days. 0 keeps it forever.")
    }
}
