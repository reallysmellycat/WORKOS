import Foundation

public struct MergeResult: Sendable {
    public var messages: [CapturedMessage]
    public var added: Int
    public var duplicatesSkipped: Int
    /// True when the new messages could not be connected to what we already
    /// had; a gap marker was placed instead of guessing.
    public var gapInserted: Bool
}

/// Merges newly captured messages into a conversation without duplicating
/// or reordering anything, and without inventing content.
public enum TranscriptMerger {
    /// Minimum similarity for two OCR'd messages to count as the same one.
    public static let ocrMatchThreshold = 0.88

    /// Merge messages that carry exact timestamps (LINE export). A message
    /// is a duplicate when sender, minute and text match. A message really
    /// sent twice in the same minute is kept twice (counts are compared).
    public static func mergeTimestamped(existing: [CapturedMessage], incoming: [CapturedMessage]) -> MergeResult {
        func key(_ m: CapturedMessage) -> String {
            let minute = m.timestamp.map { Int($0.timeIntervalSince1970 / 60) }.map(String.init) ?? "?"
            return "\(m.sender ?? "")|\(minute)|\(TextTools.comparisonKey(m.text))"
        }
        var available: [String: Int] = [:]
        for m in existing { available[key(m), default: 0] += 1 }

        var result = existing
        var added = 0, skipped = 0
        for m in incoming {
            let k = key(m)
            if let n = available[k], n > 0 {
                available[k] = n - 1
                skipped += 1
            } else {
                result.append(m)
                added += 1
            }
        }
        // Stable sort: messages without a timestamp keep their place relative
        // to their neighbours by using the previous known time.
        var lastTime = Date.distantPast
        let keyed = result.enumerated().map { index, m -> (Date, Int, CapturedMessage) in
            if let t = m.timestamp { lastTime = t }
            return (m.timestamp ?? lastTime, index, m)
        }
        let sorted = keyed.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
        return MergeResult(messages: sorted, added: added, duplicatesSkipped: skipped, gapInserted: false)
    }

    /// Merge a sequence captured from the screen (no reliable timestamps).
    /// Handles scrolling down (new messages after), scrolling up (older
    /// messages before) and re-captures of what we already have.
    public static func mergeSequence(existing: [CapturedMessage], incoming: [CapturedMessage]) -> MergeResult {
        guard !incoming.isEmpty else {
            return MergeResult(messages: existing, added: 0, duplicatesSkipped: 0, gapInserted: false)
        }
        guard !existing.isEmpty else {
            return MergeResult(messages: incoming, added: incoming.count, duplicatesSkipped: 0, gapInserted: false)
        }

        // Already fully contained (user scrolled within known history).
        if contains(existing, incoming) {
            return MergeResult(messages: existing, added: 0, duplicatesSkipped: incoming.count, gapInserted: false)
        }

        // Scrolled down: end of existing == start of incoming.
        if let k = overlap(tail: existing, head: incoming) {
            var merged = existing
            merged.append(contentsOf: incoming[k...])
            return MergeResult(messages: merged, added: incoming.count - k, duplicatesSkipped: k, gapInserted: false)
        }

        // Scrolled up: end of incoming == start of existing.
        if let k = overlap(tail: incoming, head: existing) {
            var merged = Array(incoming[..<(incoming.count - k)])
            merged.append(contentsOf: existing)
            return MergeResult(messages: merged, added: incoming.count - k, duplicatesSkipped: k, gapInserted: false)
        }

        // No overlap: append after a visible gap marker. Never guess.
        var tail = incoming
        tail[0].precededByGap = true
        return MergeResult(messages: existing + tail, added: incoming.count, duplicatesSkipped: 0, gapInserted: true)
    }

    static func same(_ a: CapturedMessage, _ b: CapturedMessage) -> Bool {
        if a.direction != b.direction && a.direction != .unknown && b.direction != .unknown { return false }
        let x = TextTools.comparisonKey(a.text), y = TextTools.comparisonKey(b.text)
        if x == y { return true }
        // Tolerate OCR noise only for longer texts; short ones must match exactly.
        guard min(x.count, y.count) >= 6 else { return false }
        return TextTools.similarity(a.text, b.text) >= ocrMatchThreshold
    }

    /// Largest k such that the last k of `tail` match the first k of `head`.
    /// A single-message overlap counts only if that message is distinctive
    /// (long enough not to be a coincidence like "OK").
    static func overlap(tail: [CapturedMessage], head: [CapturedMessage]) -> Int? {
        let maxK = min(tail.count, head.count)
        guard maxK > 0 else { return nil }
        for k in stride(from: maxK, through: 1, by: -1) {
            let a = tail[(tail.count - k)...], b = head[..<k]
            if zip(a, b).allSatisfy({ same($0, $1) }) {
                if k == 1 && TextTools.comparisonKey(head[0].text).count < 8 { return nil }
                return k
            }
        }
        return nil
    }

    static func contains(_ haystack: [CapturedMessage], _ needle: [CapturedMessage]) -> Bool {
        guard needle.count <= haystack.count else { return false }
        if needle.count == 1 && TextTools.comparisonKey(needle[0].text).count < 8 {
            // Too short to tell apart from a new identical message: only
            // treat as duplicate if it is the last message we have.
            return same(haystack[haystack.count - 1], needle[0])
        }
        for start in 0...(haystack.count - needle.count) {
            if zip(haystack[start..<(start + needle.count)], needle).allSatisfy({ same($0, $1) }) { return true }
        }
        return false
    }
}
