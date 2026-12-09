import Testing
import EarshotCore

struct TokenStoreHintTests {
    @Test func hints() {
        let missing = TokenStoreError(operation: .save, status: -34018)
        let locked = TokenStoreError(operation: .read, status: -25308)
        let other = TokenStoreError(operation: .read, status: -50)
        #expect(missing.hint == "This copy of SoundMargin is not allowed to use the Keychain. Install SoundMargin through TestFlight.")
        #expect(locked.hint == "Unlock this device, then try again.")
        #expect(other.hint == nil)
        #expect(TokenStoreError.missingEntitlement == -34018)
        #expect(TokenStoreError.interactionNotAllowed == -25308)
    }

    @Test func issueMessageAddsHint() {
        let missing = TokenStoreError(operation: .save, status: -34018)
        #expect(SetupIssue.keychain(missing).message
            == "SoundMargin could not save the token in the Keychain (error -34018). This copy of SoundMargin is not allowed to use the Keychain. Install SoundMargin through TestFlight.")
        let other = TokenStoreError(operation: .save, status: -50)
        #expect(SetupIssue.keychain(other).message == other.message)
    }
}
