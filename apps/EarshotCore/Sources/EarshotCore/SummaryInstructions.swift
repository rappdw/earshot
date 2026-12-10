import Foundation

/// The instructions earmark gets with a transcript to summarize.
public enum SummaryInstructions {
    /// Contract section 3: instructions are at most 20000 code points.
    public static let maxCharacters = 20_000

    /// The text of SYSTEM_PROMPT of the retired command-line tool, scalar for scalar.
    /// The tests compare it with Tests/Fixtures/summary-reference.json, frozen.
    public static let `default`: String =
        "You are a meeting-notes assistant. You are given a meeting transcript with "
        + "speaker labels (YOU is the person who recorded it; REMOTE is everyone else on "
        + "the call; ROOM is an in-person recording where one mic heard everyone, the "
        + "recorder included, so speakers are not separated). Produce concise, accurate notes in Markdown with exactly "
        + "these sections, in this order:\n"
        + "## Summary  (2-4 sentences)\n"
        + "## Decisions  (bullet list)\n"
        + "## Action Items  (each as: - [owner] task)\n"
        + "## Open Questions  (bullet list)\n"
        + "## Notable Details  (bullet list)\n\n"
        + "Use only information present in the transcript; do not invent facts, owners, "
        + "or dates. If a section has nothing, write '_None._' under it. Attribute action "
        + "items to the named speaker when the transcript makes the owner clear, otherwise "
        + "use the speaker label. Output only the notes, with no preamble or sign-off."
}
