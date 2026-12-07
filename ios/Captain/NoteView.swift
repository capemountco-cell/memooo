import SwiftUI
import AVFoundation

/// One meeting: your notes, the write-up, the transcript, and playback.
struct NoteView: View {
    @EnvironmentObject private var store: NoteStore
    @Environment(\.dismiss) private var dismiss
    let noteID: String
    @State private var tab: Tab = .writeup
    @State private var editedNotes = ""
    @State private var copied = false
    @State private var renaming = false
    @State private var newTitle = ""
    @StateObject private var player = Player()

    enum Tab { case notes, writeup, transcript }

    var body: some View {
        Group {
            if let note = store.note(noteID) {
                content(note)
            } else {
                Text("This note was deleted.").foregroundStyle(Theme.muted)
            }
        }
        .background(Theme.page)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.page, for: .navigationBar)
    }

    @ViewBuilder
    private func content(_ note: Note) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Label11(text: meta(note)).padding(.bottom, 6)
                Text(note.title.uppercased())
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(Theme.taupe)
                    .onTapGesture {
                        newTitle = note.title
                        renaming = true
                    }
                    .accessibilityHint("Tap to rename")

                if !note.audioFile.isEmpty {
                    PlayerBar(player: player, file: store.recordings.appendingPathComponent(note.audioFile))
                        .padding(.top, 18)
                }

                switch note.stage {
                case .recording:
                    Working(text: "Still recording…")
                case .transcribing:
                    Working(text: "Transcribing the call…")
                case .writingUp:
                    Working(text: "Writing it up…")
                    transcript(note)
                case .failed:
                    Failed(message: note.error ?? "Something went wrong.") {
                        note.isLive ? store.writeUpAgain(note.id) : store.process(note.id)
                    }
                    if !note.transcript.isEmpty { transcript(note) }
                case .done:
                    if !note.speakers.isEmpty {
                        FlowRow(items: note.speakers).padding(.top, 18)
                    }
                    Picker("View", selection: $tab) {
                        Text("My notes").tag(Tab.notes)
                        Text("Written up").tag(Tab.writeup)
                        Text("Transcript").tag(Tab.transcript)
                    }
                    .pickerStyle(.segmented)
                    .padding(.top, 18)
                    switch tab {
                    case .notes:
                        notesEditor(note)
                    case .writeup:
                        if let writeup = note.writeup {
                            WriteupView(writeup: writeup)
                        } else {
                            Text("No write-up yet.").foregroundStyle(Theme.muted).padding(.top, 20)
                        }
                    case .transcript:
                        if note.transcript.isEmpty {
                            Text("Nothing was transcribed.").foregroundStyle(Theme.muted).padding(.top, 20)
                        } else {
                            transcript(note)
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    ShareLink(item: store.text(of: note)) { Label("Share", systemImage: "square.and.arrow.up") }
                    Button {
                        UIPasteboard.general.string = store.text(of: note)
                    } label: { Label("Copy as Markdown", systemImage: "doc.on.doc") }
                    Button {
                        tab = .writeup
                        note.isLive ? store.writeUpAgain(note.id) : store.process(note.id)
                    } label: { Label("Write up again", systemImage: "arrow.clockwise") }
                        .disabled(note.transcript.isEmpty && note.myNotes.isEmpty)
                    Button(role: .destructive) {
                        player.stop()
                        store.delete(note.id)
                        dismiss()
                    } label: { Label("Delete", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis.circle").accessibilityLabel("More")
                }
            }
        }
        .alert("Rename", isPresented: $renaming) {
            TextField("Title", text: $newTitle)
            Button("Save") { store.rename(note.id, to: newTitle) }
            Button("Cancel", role: .cancel) {}
        }
    }

    @ViewBuilder
    private func notesEditor(_ note: Note) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            TextEditor(text: $editedNotes)
                .font(.system(size: 16))
                .scrollContentBackground(.hidden)
                .frame(minHeight: 220)
                .padding(10)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
                .onAppear { editedNotes = note.myNotes }
                .onChange(of: editedNotes) { _, text in store.setMyNotes(note.id, text) }
            Text("Edit your notes, then use Write up again to fold them in.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.muted)
        }
        .padding(.top, 16)
    }

    private func meta(_ note: Note) -> String {
        let date = note.createdAt.formatted(.dateTime.month(.abbreviated).day())
        return "\(date) · \(clock(note.durationSecs))"
    }

    @ViewBuilder
    private func transcript(_ note: Note) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(note.transcript.enumerated()), id: \.offset) { _, segment in
                Button {
                    player.play(store.recordings.appendingPathComponent(note.audioFile), from: segment.startSecs)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            SpeakerChip(name: segment.speaker)
                            Text(clock(segment.startSecs))
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.muted)
                                .monospacedDigit()
                        }
                        Text(segment.text)
                            .font(.system(size: 16))
                            .foregroundStyle(Theme.ink)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
                }
                .buttonStyle(.plain)
                .accessibilityHint("Plays the recording from here")
            }
        }
        .padding(.top, 16)
    }
}

private struct WriteupView: View {
    let writeup: Writeup

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            ForEach(writeup.sections, id: \.self) { section in
                VStack(alignment: .leading, spacing: 8) {
                    Text(section.heading).font(.system(size: 19, weight: .medium)).foregroundStyle(Theme.ink)
                    ForEach(section.points, id: \.self) { point in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Circle().fill(Theme.taupe).frame(width: 5, height: 5).offset(y: -3)
                            // Your own points in ink, what Captain added in grey, as on the Mac.
                            Text(point.text)
                                .font(.system(size: 16))
                                .foregroundStyle(point.fromYou ? Theme.ink : Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            if !writeup.actionItems.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Action items").font(.system(size: 19, weight: .medium)).padding(.bottom, 8)
                    ForEach(writeup.actionItems, id: \.self) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Image(systemName: "square").foregroundStyle(Theme.muted)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.task).font(.system(size: 16)).fixedSize(horizontal: false, vertical: true)
                                let detail = [item.owner, item.due].filter { !$0.isEmpty }.joined(separator: " · ")
                                if !detail.isEmpty {
                                    Text(detail).font(.system(size: 13)).foregroundStyle(Theme.muted)
                                }
                            }
                        }
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
                    }
                }
            }
        }
        .padding(.top, 20)
    }
}

private struct Working: View {
    let text: String
    var body: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(text).font(.system(size: 15)).foregroundStyle(Theme.soft)
        }
        .padding(.top, 24)
    }
}

private struct Failed: View {
    let message: String
    let retry: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(message).font(.system(size: 15)).foregroundStyle(Theme.rec)
            Button("Try again", action: retry)
                .font(.system(size: 15, weight: .medium))
                .padding(.horizontal, 16)
                .frame(height: 40)
                .foregroundStyle(Theme.buttonInk)
                .background(Theme.button, in: RoundedRectangle(cornerRadius: 10))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
        .padding(.top, 20)
    }
}

/// Speaker chips that wrap onto more lines.
private struct FlowRow: View {
    let items: [String]
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { ForEach(items, id: \.self) { SpeakerChip(name: $0) } }
            VStack(alignment: .leading, spacing: 6) { ForEach(items, id: \.self) { SpeakerChip(name: $0) } }
        }
    }
}

/// Plays the recording; tapping a transcript line jumps to it.
@MainActor
final class Player: ObservableObject {
    @Published var playing = false
    private var audio: AVAudioPlayer?
    private var loaded: URL?

    func play(_ url: URL, from secs: Int? = nil) {
        if loaded != url {
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            try? AVAudioSession.sharedInstance().setActive(true)
            audio = try? AVAudioPlayer(contentsOf: url)
            loaded = url
        }
        if let secs { audio?.currentTime = TimeInterval(secs) }
        audio?.play()
        playing = audio?.isPlaying ?? false
    }

    func toggle(_ url: URL) {
        if playing {
            audio?.pause()
            playing = false
        } else {
            play(url)
        }
    }

    func stop() {
        audio?.stop()
        playing = false
    }
}

private struct PlayerBar: View {
    @ObservedObject var player: Player
    let file: URL
    var body: some View {
        Button {
            player.toggle(file)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: player.playing ? "pause.fill" : "play.fill")
                Text(player.playing ? "Pause" : "Play recording").font(.system(size: 15, weight: .medium))
            }
            .padding(.horizontal, 14)
            .frame(height: 38)
            .foregroundStyle(Theme.ink)
            .background(Theme.chip, in: Capsule())
        }
    }
}
