import Foundation

/// One turn of the conversation.
struct Segment: Codable, Hashable {
    var speaker: String
    var startSecs: Int
    var text: String
}

/// The write-up, in the same shape the Mac app and the backend use.
struct Writeup: Codable, Hashable {
    struct Point: Codable, Hashable {
        var text: String
        var fromYou: Bool
    }
    struct Section: Codable, Hashable {
        var heading: String
        var points: [Point]
    }
    struct ActionItem: Codable, Hashable {
        var task: String
        var owner: String
        var due: String
    }
    var title: String
    var sections: [Section]
    var actionItems: [ActionItem]
}

/// Where a note is on its way to being finished.
enum NoteStage: String, Codable {
    /// Being recorded live on this phone.
    case recording
    /// An imported recording waiting for its transcript.
    case transcribing
    case writingUp
    case done
    case failed
}

/// A meeting: recorded live on the phone, or a call recording imported into it.
struct Note: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var createdAt: Date
    var durationSecs: Int
    /// The recording's file name inside the app's Recordings folder ("" when none was kept).
    var audioFile: String
    var transcript: [Segment]
    var writeup: Writeup?
    var stage: NoteStage
    var error: String?
    /// What the user typed during the meeting. Optional so notes saved by
    /// earlier versions of the app still open.
    var typedNotes: String?
    /// True for a note recorded live (its transcript came in as it was said).
    var live: Bool?

    static let untitled = "Untitled meeting"
    static let untitledCall = "Call recording"

    var myNotes: String { typedNotes ?? "" }
    var isLive: Bool { live ?? false }
    var hasTitle: Bool { title != Note.untitled && title != Note.untitledCall }

    var speakers: [String] {
        var seen: [String] = []
        for segment in transcript where !seen.contains(segment.speaker) {
            seen.append(segment.speaker)
        }
        return seen
    }

    /// One line for lists: the start of the write-up, the typed notes or the transcript.
    var snippet: String {
        if let first = writeup?.sections.first?.points.first?.text { return first }
        let typed = myNotes.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if !typed.isEmpty { return typed.joined(separator: " · ") }
        return transcript.first?.text ?? ""
    }
}

/// "12:04" style clock for transcript times and lengths.
func clock(_ secs: Int) -> String {
    let hours = secs / 3600, minutes = (secs % 3600) / 60, seconds = secs % 60
    if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, seconds) }
    return String(format: "%d:%02d", minutes, seconds)
}

/// "Good morning" and friends, as on the Mac.
func greeting(_ date: Date = .now) -> String {
    switch Calendar.current.component(.hour, from: date) {
    case 5..<12: return "Good morning"
    case 12..<17: return "Good afternoon"
    default: return "Good evening"
    }
}
