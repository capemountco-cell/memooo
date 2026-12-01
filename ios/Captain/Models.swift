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

/// Where an imported recording is on its way to a finished note.
enum NoteStage: String, Codable {
    case transcribing
    case writingUp
    case done
    case failed
}

/// A call recording and what Captain made of it.
struct Note: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var createdAt: Date
    var durationSecs: Int
    /// The recording's file name inside the app's Recordings folder.
    var audioFile: String
    var transcript: [Segment]
    var writeup: Writeup?
    var stage: NoteStage
    var error: String?

    static let untitled = "Call recording"

    var speakers: [String] {
        var seen: [String] = []
        for segment in transcript where !seen.contains(segment.speaker) {
            seen.append(segment.speaker)
        }
        return seen
    }
}

/// "12:04" style clock for transcript times and lengths.
func clock(_ secs: Int) -> String {
    let hours = secs / 3600, minutes = (secs % 3600) / 60, seconds = secs % 60
    if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, seconds) }
    return String(format: "%d:%02d", minutes, seconds)
}
