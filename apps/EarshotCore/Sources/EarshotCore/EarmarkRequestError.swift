import Foundation

/// A request refused on the device, before anything was sent.
public enum EarmarkRequestError: Error, Sendable, Equatable {
    case unknownLanguage(String)       // not one of the section 11 codes
    case fileMissing(field: String)    // the audio for a form field cannot be read
    case fileEmpty(field: String)      // zero bytes (earmark would answer 422)
    case fileChanged(field: String)    // its size changed while the body was written
    case invalidForm(String)           // bad boundary, field name or content type; boundary inside a text value
    case stagingFailed(String)         // the body file could not be created or written
    case emptyTranscript               // empty or only Python whitespace
    case emptyInstructions             // same test
    case instructionsTooLong(characters: Int, limit: Int) // in code points
}
