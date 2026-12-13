import Foundation

/// The conversation, as it happens.
///
/// One ordered list of segments, whether they were typed or recognised from
/// speech, so the two can be interleaved and saved in the order they
/// actually happened.
///
/// The store also handles one subtlety: when the other side types a message,
/// their device speaks it out loud, so speech recognition on this side
/// hears the same words a moment later. Those captions are dropped, or the
/// conversation would show every message twice.
final class TranscriptStore {

    /// How long a caption stays suppressed after the same words arrive as
    /// exact text. Long enough to cover the round trip of the text being
    /// sent, spoken and recognised.
    private static let suppressionWindow: TimeInterval = 15

    /// The conversation, in the order it happened.
    private(set) var segments: [TranscriptSegment] = []

    /// Messages with exact text, from either side.
    private var typedSegments: [TranscriptSegment] = []

    /// Lines recognised from the other person's speech.
    private var captionSegments: [TranscriptSegment] = []

    /// Text the other side typed, and how long its echo stays suppressed.
    private var suppressions: [(text: String, until: Date)] = []

    /// The recognition results that have already been dropped as echoes, so
    /// they stay dropped once the suppression window has passed.
    private var suppressedCaptionIDs: Set<UUID> = []

    /// Replaces the captions with the current recognition results. Partial
    /// and final results keep the same stable ID, so the UI can grow one
    /// bubble in place and then settle it without duplicating the line.
    func updateCaptions(_ lines: [CaptionService.CaptionLine]) {
        captionSegments = lines.compactMap { line in
            guard !line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            guard !suppressedCaptionIDs.contains(line.id) else { return nil }
            // Do not permanently suppress a partial result. It may still
            // diverge from the typed message before recognition settles.
            guard !line.isFinal || !isSuppressed(line.text) else {
                suppressedCaptionIDs.insert(line.id)
                return nil
            }
            return TranscriptSegment(
                id: line.id,
                speaker: .them,
                source: .asr,
                text: line.text,
                isFinal: line.isFinal,
                timestamp: line.timestamp
            )
        }
        rebuild()
    }

    /// Adds a message the user typed.
    func appendTyped(
        text: String,
        speaker: TranscriptSegment.Speaker,
        timestamp: Date = Date()
    ) {
        typedSegments.append(TranscriptSegment(
            speaker: speaker,
            source: .typed,
            text: text,
            timestamp: timestamp
        ))
        rebuild()
    }

    /// Adds text the other side typed and sent over the text channel.
    func appendRemoteText(_ text: String, timestamp: Date = Date()) {
        suppressions.append((text, timestamp.addingTimeInterval(Self.suppressionWindow)))
        typedSegments.append(TranscriptSegment(
            speaker: .them,
            source: .typed,
            text: text,
            timestamp: timestamp
        ))
        rebuild()
    }

    /// Whether a caption repeats text that already arrived as exact text.
    private func isSuppressed(_ text: String) -> Bool {
        let words = Self.words(in: text)
        guard !words.isEmpty else { return false }
        let now = Date()
        suppressions.removeAll { $0.until <= now }
        return suppressions.contains { entry in
            let typedWords = Self.words(in: entry.text)
            guard !typedWords.isEmpty else { return false }

            // One- or two-word messages must match exactly. This prevents a
            // typed "ok" from suppressing words such as "booking" or
            // "token".
            if min(words.count, typedWords.count) <= 2 {
                return words == typedWords
            }

            // Recognition may return a shorter fragment of a spoken typed
            // message, but the matching words must remain whole words and in
            // order. Do not suppress on a loose character substring match.
            return Self.containsContiguous(words, in: typedWords)
                || Self.containsContiguous(typedWords, in: words)
        }
    }

    private func rebuild() {
        segments = (typedSegments + captionSegments).sorted { $0.timestamp < $1.timestamp }
    }

    private static func words(in text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    private static func containsContiguous(_ needle: [String], in haystack: [String]) -> Bool {
        guard !needle.isEmpty, needle.count <= haystack.count else { return false }
        for start in 0...(haystack.count - needle.count) {
            let end = start + needle.count
            if Array(haystack[start..<end]) == needle { return true }
        }
        return false
    }
}
