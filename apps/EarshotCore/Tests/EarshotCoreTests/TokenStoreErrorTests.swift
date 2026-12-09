import Testing
import EarshotCore

struct TokenStoreErrorTests {
    @Test func messagesNameOperationAndStatus() {
        let read = TokenStoreError(operation: .read, status: -25308)
        let save = TokenStoreError(operation: .save, status: -34018)
        let remove = TokenStoreError(operation: .delete, status: -25244)
        #expect(read.message == "SoundMargin could not read the token from the Keychain (error -25308).")
        #expect(save.message == "SoundMargin could not save the token in the Keychain (error -34018).")
        #expect(remove.message == "SoundMargin could not remove the token from the Keychain (error -25244).")
        #expect(save.description == "TokenStoreError(save, -34018)")
        for error in [read, save, remove] {
            #expect(!error.message.contains("\u{2014}"))
            #expect(!error.description.contains("\u{2014}"))
        }
        #expect(read == TokenStoreError(operation: .read, status: -25308))
        #expect(read != save)
    }
}
