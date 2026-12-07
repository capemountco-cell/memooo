import Foundation
import AVFoundation

/// The notes on this iPhone: a JSON file plus the recordings beside it, in the
/// app's Documents folder. Importing a recording copies it in, then runs it
/// through transcription and the write-up, saving after each step so nothing
/// is lost if the app is closed half way.
@MainActor
final class NoteStore: ObservableObject {
    @Published private(set) var notes: [Note] = []
    @Published var lastError: String?

    private let folder: URL
    private var file: URL { folder.appendingPathComponent("notes.json") }
    var recordings: URL { folder.appendingPathComponent("Recordings", isDirectory: true) }

    init() {
        folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: recordings, withIntermediateDirectories: true)
        load()
        // Anything interrupted mid-way (the app was closed) picks up again.
        for var note in notes where note.stage == .recording {
            // The app was closed mid-recording: keep what was captured.
            note.stage = note.transcript.isEmpty && note.myNotes.isEmpty ? .done : .writingUp
            update(note)
        }
        for note in notes where note.stage == .transcribing || note.stage == .writingUp {
            process(note.id)
        }
    }

    func note(_ id: String) -> Note? { notes.first { $0.id == id } }

    /// Copy a shared or picked recording in and start making a note of it.
    @discardableResult
    func importRecording(from url: URL) -> String? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let id = UUID().uuidString
        let ext = url.pathExtension.isEmpty ? "m4a" : url.pathExtension.lowercased()
        let target = recordings.appendingPathComponent("\(id).\(ext)")
        do {
            try FileManager.default.copyItem(at: url, to: target)
        } catch {
            lastError = "Couldn't open that recording: \(error.localizedDescription)"
            return nil
        }
        let name = url.deletingPathExtension().lastPathComponent
        let note = Note(
            id: id,
            title: name.isEmpty || name.hasPrefix("Audio") ? Note.untitledCall : name,
            createdAt: Self.recordedAt(url) ?? Date(),
            durationSecs: Self.duration(of: target),
            audioFile: target.lastPathComponent,
            transcript: [],
            writeup: nil,
            stage: .transcribing,
            error: nil
        )
        notes.insert(note, at: 0)
        save()
        process(id)
        return id
    }

    /// Transcribe and write up, from wherever the note got to.
    func process(_ id: String) {
        guard var note = note(id) else { return }
        if note.stage == .failed {
            note.stage = note.transcript.isEmpty ? .transcribing : .writingUp
            note.error = nil
            update(note)
        }
        Task {
            do {
                if note.isLive, note.transcript.isEmpty, note.myNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    throw Backend.Failure(message: "Nothing was said or typed, so there's nothing to write up.")
                }
                if note.transcript.isEmpty, !note.isLive {
                    let audio = recordings.appendingPathComponent(note.audioFile)
                    let result = try await Backend.transcribe(file: audio)
                    guard !result.segments.isEmpty else {
                        throw Backend.Failure(message: "No speech was found in this recording.")
                    }
                    note.transcript = result.segments
                    if result.durationSecs > 0 { note.durationSecs = result.durationSecs }
                    note.stage = .writingUp
                    update(note)
                }
                let latest = self.note(id) ?? note
                let writeup = try await Backend.writeUp(
                    transcript: latest.transcript,
                    myNotes: latest.myNotes,
                    title: latest.hasTitle ? latest.title : ""
                )
                note = self.note(id) ?? latest
                note.writeup = writeup
                if !note.hasTitle, !writeup.title.isEmpty { note.title = writeup.title }
                note.stage = .done
                update(note)
            } catch {
                note.stage = .failed
                note.error = error.localizedDescription
                update(note)
            }
        }
    }

    // MARK: Live notes

    /// A new note recorded on this phone. Returns its id and where its audio goes.
    func createLiveNote() -> (id: String, audio: URL) {
        let id = UUID().uuidString
        let audio = recordings.appendingPathComponent("\(id).m4a")
        let note = Note(
            id: id, title: Note.untitled, createdAt: Date(), durationSecs: 0,
            audioFile: audio.lastPathComponent, transcript: [], writeup: nil,
            stage: .recording, error: nil, typedNotes: "", live: true
        )
        notes.insert(note, at: 0)
        save()
        return (id, audio)
    }

    /// Finished lines from the live transcript, each put in at its place in
    /// time and joined onto the same speaker's turn when it continues it.
    func appendSegments(_ id: String, _ segments: [Segment]) {
        guard var note = note(id) else { return }
        for incoming in segments {
            let text = incoming.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let at = (note.transcript.lastIndex { $0.startSecs <= incoming.startSecs }).map { $0 + 1 } ?? 0
            let continues: Bool = {
                guard at > 0 else { return false }
                let previous = note.transcript[at - 1]
                guard previous.speaker == incoming.speaker else { return false }
                let unfinished = !(previous.text.last.map { ".?!".contains($0) } ?? false)
                return incoming.startSecs - previous.startSecs <= 30 || unfinished
            }()
            if continues {
                note.transcript[at - 1].text += " " + text
            } else {
                note.transcript.insert(Segment(speaker: incoming.speaker, startSecs: incoming.startSecs, text: text), at: at)
            }
        }
        update(note)
    }

    func setMyNotes(_ id: String, _ text: String) {
        guard var note = note(id), note.myNotes != text else { return }
        note.typedNotes = text
        update(note)
    }

    /// Recording stopped: keep its length and write it up.
    func finishLive(_ id: String, durationSecs: Int) {
        guard var note = note(id) else { return }
        note.durationSecs = durationSecs
        let audio = recordings.appendingPathComponent(note.audioFile)
        if !FileManager.default.fileExists(atPath: audio.path) { note.audioFile = "" }
        note.stage = .writingUp
        update(note)
        process(id)
    }

    /// Run the write-up again (after more notes were typed, say).
    func writeUpAgain(_ id: String) {
        guard var note = note(id), !note.transcript.isEmpty || !note.myNotes.isEmpty else { return }
        note.stage = .writingUp
        note.error = nil
        update(note)
        process(id)
    }

    func rename(_ id: String, to title: String) {
        guard var note = note(id) else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        note.title = trimmed.isEmpty ? Note.untitled : trimmed
        update(note)
    }

    func delete(_ id: String) {
        guard let note = note(id) else { return }
        if !note.audioFile.isEmpty {
            try? FileManager.default.removeItem(at: recordings.appendingPathComponent(note.audioFile))
        }
        notes.removeAll { $0.id == id }
        save()
    }

    /// The note as plain text, for sharing.
    func text(of note: Note) -> String {
        var lines = ["# \(note.title)", ""]
        if !note.myNotes.isEmpty {
            lines += ["## My notes", note.myNotes, ""]
        }
        if let writeup = note.writeup {
            for section in writeup.sections {
                lines.append("## \(section.heading)")
                lines += section.points.map { "- \($0.text)" }
                lines.append("")
            }
            if !writeup.actionItems.isEmpty {
                lines.append("## Action items")
                for item in writeup.actionItems {
                    let who = item.owner.isEmpty ? "" : " (\(item.owner))"
                    let due = item.due.isEmpty ? "" : ", \(item.due)"
                    lines.append("- [ ] \(item.task)\(who)\(due)")
                }
                lines.append("")
            }
        }
        lines.append("## Transcript")
        lines += note.transcript.map { "[\(clock($0.startSecs))] \($0.speaker): \($0.text)" }
        return lines.joined(separator: "\n")
    }

    private func update(_ note: Note) {
        guard let index = notes.firstIndex(where: { $0.id == note.id }) else { return }
        notes[index] = note
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: file) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        notes = (try? decoder.decode([Note].self, from: data)) ?? []
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(notes) else { return }
        try? data.write(to: file, options: .atomic)
    }

    private static func duration(of url: URL) -> Int {
        guard let player = try? AVAudioPlayer(contentsOf: url) else { return 0 }
        return Int(player.duration.rounded())
    }

    private static func recordedAt(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
    }
}
