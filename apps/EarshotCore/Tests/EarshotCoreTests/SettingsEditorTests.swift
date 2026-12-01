import Foundation
import Testing
import EarshotCore

struct SettingsEditorTests {
    @Test func saveValidatesAndStores() throws {
        let prefs = MemoryPreferences()
        prefs.set("https://earmark.example.invalid", forKey: PreferenceKey.serverURL)
        var editor = SettingsEditor(saved: EarshotSettings())
        editor.draft.userName = "  Alex "
        editor.draft.glossary = "a, b"
        editor.draft.language = "EN"
        editor.draft.defaultContext = .personal
        editor.draft.audioRetentionDays = 30
        #expect(editor.hasChanges)
        let editorSaved = editor.save(to: prefs)
        #expect(editorSaved)
        let stored = EarshotSettings.decode(prefs.data(forKey: PreferenceKey.settings))
        #expect(stored == EarshotSettings(userName: "Alex", glossary: "a, b", language: "en",
                                          defaultContext: .personal, audioRetentionDays: 30))
        #expect(editor.saved == stored)
        #expect(editor.draft == stored)
        #expect(!editor.hasChanges)
        #expect(editor.message == nil)
        #expect(Set(prefs.values.keys) == [PreferenceKey.serverURL, PreferenceKey.settings])
        #expect(prefs.string(forKey: PreferenceKey.serverURL) == "https://earmark.example.invalid")
    }

    @Test func refusalWritesNothing() {
        let prefs = MemoryPreferences()
        var editor = SettingsEditor(saved: EarshotSettings())
        editor.draft.audioRetentionDays = 3651
        let editorSaved = editor.save(to: prefs)
        #expect(!editorSaved)
        #expect(editor.message == SettingsProblem.retentionDaysOutOfRange(3651).message)
        #expect(prefs.values.isEmpty)
        #expect(editor.saved == EarshotSettings())

        editor.draft.audioRetentionDays = 14
        #expect(editor.message == nil)
        editor.draft.language = "xx"
        let editorSaved2 = editor.save(to: prefs)
        #expect(!editorSaved2)
        #expect(editor.message == SettingsProblem.unknownLanguage("xx").message)
        #expect(prefs.values.isEmpty)
        #expect(editor.saved == EarshotSettings())
    }

    @Test func revertRestores() {
        var editor = SettingsEditor(saved: EarshotSettings(userName: "Alex"))
        editor.draft.userName = "Other"
        editor.draft.audioRetentionDays = 9999
        _ = editor.save(to: MemoryPreferences())
        #expect(editor.message != nil)
        editor.revert()
        #expect(editor.draft == editor.saved)
        #expect(editor.message == nil)
        #expect(!editor.hasChanges)
    }

    @Test func hasChanges() {
        var editor = SettingsEditor(saved: EarshotSettings())
        #expect(!editor.hasChanges)
        editor.draft.glossary = "x"
        #expect(editor.hasChanges)
        editor.draft.glossary = ""
        #expect(!editor.hasChanges)
    }

    @Test func languageChoicesAreContractCodes() {
        #expect(SettingsEditor.languageChoices.count == 100)
        #expect(SettingsEditor.languageChoices == SettingsEditor.languageChoices.sorted())
        #expect(Set(SettingsEditor.languageChoices) == WhisperLanguage.codes)
    }

    @Test func fieldsPerPlatform() {
        #expect(SettingsField.fields(on: .iPhone)
            == [.userName, .glossary, .language, .defaultContext, .audioRetentionDays])
        #expect(SettingsField.fields(on: .mac) == [.userName, .glossary, .language, .defaultContext])
    }

    @Test func macKeepsStoredRetention() throws {
        let prefs = MemoryPreferences()
        var editor = SettingsEditor(saved: EarshotSettings(audioRetentionDays: 45))
        editor.draft.userName = "Alex"
        let editorSaved = editor.save(to: prefs)
        #expect(editorSaved)
        #expect(EarshotSettings.decode(prefs.data(forKey: PreferenceKey.settings)).audioRetentionDays == 45)
    }
}
