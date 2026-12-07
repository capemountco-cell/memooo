import Foundation

/// The same rules the Mac app uses, ported: find passages in past notes that
/// may answer a question, tell real questions from asides, and split an
/// answer's [1] markers out of its text.
enum Search {
    struct Hit: Hashable {
        let noteID: String
        let noteTitle: String
        let date: Date
        let text: String
        let score: Int
    }

    static let passageChars = 420

    private static let stopwords: Set<String> = [
        "a", "about", "after", "again", "all", "also", "am", "an", "and", "any", "are", "as", "at", "back", "be",
        "because", "been", "before", "being", "but", "by", "can", "could", "did", "do", "does", "doing", "done", "for",
        "from", "get", "got", "had", "has", "have", "having", "he", "her", "here", "him", "his", "how", "i", "if", "in",
        "into", "is", "it", "its", "just", "know", "last", "let", "like", "me", "more", "my", "need", "no", "not", "now",
        "of", "on", "once", "one", "or", "our", "out", "over", "really", "remember", "said", "say", "she", "should",
        "so", "some", "than", "that", "the", "their", "them", "then", "there", "these", "they", "think", "this",
        "those", "time", "to", "too", "up", "us", "very", "want", "was", "we", "were", "what", "when", "where",
        "which", "while", "who", "whom", "why", "will", "with", "would", "yeah", "yes", "you", "your",
    ]

    static func tokens(_ text: String) -> [String] {
        text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    /// Fold simple English plurals so "trials" finds "trial".
    static func stem(_ word: String) -> String {
        guard word.count >= 4 else { return word }
        if word.hasSuffix("ies") { return String(word.dropLast(3)) + "y" }
        if word.hasSuffix("s"), !word.hasSuffix("ss") { return String(word.dropLast()) }
        return word
    }

    static func keywords(_ question: String) -> [String] {
        var out: [String] = []
        for word in tokens(question) where word.count >= 2 && !stopwords.contains(word) {
            let s = stem(word)
            if !out.contains(s) { out.append(s) }
        }
        return out
    }

    /// Passages from past notes about `question`, best first, leaving out the meeting being recorded.
    static func search(_ notes: [Note], question: String, excluding: String?, limit: Int = 6) -> [Hit] {
        let terms = keywords(question)
        guard !terms.isEmpty else { return [] }
        let needed = max(1, (terms.count + 2) / 3)
        var hits: [Hit] = []
        for note in notes where note.id != excluding {
            var found: [Hit] = []
            for passage in passages(note) {
                let words = Set(tokens(passage).map(stem))
                let score = terms.filter { words.contains($0) }.count
                if score >= needed {
                    found.append(Hit(noteID: note.id, noteTitle: note.title, date: note.createdAt, text: trim(passage), score: score))
                }
            }
            found.sort { $0.score > $1.score }
            var seen = Set<String>()
            hits += found.filter { seen.insert($0.text).inserted }.prefix(2)
        }
        hits.sort { $0.score != $1.score ? $0.score > $1.score : $0.date > $1.date }
        return Array(hits.prefix(limit))
    }

    private static func passages(_ note: Note) -> [String] {
        var out: [String] = []
        if let writeup = note.writeup {
            for section in writeup.sections {
                out += section.points.map { "\(section.heading): \($0.text)" }
            }
            for item in writeup.actionItems {
                let owner = item.owner.isEmpty ? "" : " (\(item.owner))"
                let due = item.due.isEmpty ? "" : ", due \(item.due)"
                out.append("Action item: \(item.task)\(owner)\(due)")
            }
        }
        for line in note.myNotes.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { out.append("\(note.title) notes: \(trimmed)") }
        }
        var i = 0
        while i < note.transcript.count {
            let window = note.transcript[i..<min(i + 3, note.transcript.count)]
            out.append(window.map { "\($0.speaker): \($0.text)" }.joined(separator: " "))
            i += 3
        }
        return out
    }

    private static func trim(_ text: String) -> String {
        text.count <= passageChars ? text : String(text.prefix(passageChars)).trimmingCharacters(in: .whitespaces) + "…"
    }

    // MARK: Questions

    private static let asides: Set<String> = [
        "right", "okay", "ok", "yeah", "yes", "no", "really", "you know", "know what i mean", "does that make sense",
        "make sense", "sorry", "huh", "what", "hello", "can you hear me", "are you there",
    ]

    /// The last sentence of a line ("Fair. But why 14 days?" → "But why 14 days?").
    static func questionOf(_ line: String) -> String {
        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        var last = text
        var start = text.startIndex
        var i = text.startIndex
        while i < text.endIndex {
            let c = text[i]
            let next = text.index(after: i)
            if ".!?".contains(c), next < text.endIndex, text[next] == " " {
                start = text.index(after: next)
            }
            i = next
        }
        last = String(text[start...])
        return last
    }

    /// A finished line worth looking up: ends in "?", four words or more, not an aside.
    static func isQuestion(_ line: String) -> Bool {
        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasSuffix("?") else { return false }
        let bare = text.lowercased().filter { !".,!?".contains($0) }.trimmingCharacters(in: .whitespaces)
        if asides.contains(bare) { return false }
        return questionOf(text).split(separator: " ").count >= 4
    }

    // MARK: Citations

    struct Part: Hashable {
        var text: String
        var refs: [Int]
    }

    /// "Decided in March.[1] Fewer paid.[2]" → text runs with the source numbers after them.
    static func citationParts(_ answer: String) -> [Part] {
        var parts: [Part] = []
        var current = ""
        var i = answer.startIndex
        while i < answer.endIndex {
            if answer[i] == "[", let close = answer[i...].firstIndex(of: "]"),
               let n = Int(answer[answer.index(after: i)..<close]) {
                if !current.isEmpty { parts.append(Part(text: current, refs: [])); current = "" }
                if parts.isEmpty { parts.append(Part(text: "", refs: [])) }
                parts[parts.count - 1].refs.append(n)
                i = answer.index(after: close)
                continue
            }
            current.append(answer[i])
            i = answer.index(after: i)
        }
        if !current.isEmpty { parts.append(Part(text: current, refs: [])) }
        return parts
    }
}
