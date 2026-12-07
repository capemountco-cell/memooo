import SwiftUI
import UniformTypeIdentifiers

/// Home, as on the Mac: start a note, search every meeting, recent notes.
/// Call recordings from the Phone app come in through Import or the Share sheet.
struct HomeView: View {
    @EnvironmentObject private var store: NoteStore
    @Binding var path: [Route]
    @State private var importing = false
    @State private var query = ""
    @State private var showHowTo = false

    private var recording: Note? { store.notes.first { $0.stage == .recording } }

    private var shown: [Note] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return store.notes }
        return store.notes.filter { note in
            let haystack = "\(note.title) \(note.myNotes) \(note.snippet) \(note.transcript.map(\.text).joined(separator: " "))".lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Label11(text: Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                    .padding(.bottom, 6)
                Text(greeting().uppercased())
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(Theme.taupe)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .padding(.bottom, 22)

                if let recording {
                    Button {
                        path = [.recording(recording.id)]
                    } label: {
                        HStack(spacing: 8) {
                            Circle().fill(Theme.rec).frame(width: 8, height: 8)
                            Text("Back to recording").font(.system(size: 17, weight: .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .foregroundStyle(Theme.buttonInk)
                        .background(Theme.button, in: RoundedRectangle(cornerRadius: 14))
                    }
                } else {
                    HStack(spacing: 10) {
                        Button(action: startNote) {
                            HStack(spacing: 8) {
                                Circle().fill(Theme.rec).frame(width: 8, height: 8)
                                Text("Start a note").font(.system(size: 17, weight: .medium))
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .foregroundStyle(Theme.buttonInk)
                            .background(Theme.button, in: RoundedRectangle(cornerRadius: 14))
                        }
                        Button {
                            importing = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "phone.arrow.down.left")
                                Text("Import a call").font(.system(size: 15, weight: .medium))
                            }
                            .padding(.horizontal, 14)
                            .frame(height: 52)
                            .foregroundStyle(Theme.ink)
                            .background(Theme.chip, in: RoundedRectangle(cornerRadius: 14))
                        }
                        .accessibilityHint("Pick a call recording or other audio file to transcribe and write up")
                    }
                }

                if let error = store.lastError {
                    Text(error)
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.rec)
                        .padding(.top, 12)
                }

                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                    TextField("Search every meeting", text: $query)
                        .font(.system(size: 16))
                        .submitLabel(.search)
                }
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(Theme.chip, in: RoundedRectangle(cornerRadius: 12))
                .padding(.top, 20)

                Label11(text: query.isEmpty ? "Recent notes" : "Matching “\(query)”")
                    .padding(.top, 26)
                    .padding(.bottom, 4)

                if shown.isEmpty {
                    Text(query.isEmpty
                         ? "Your notes appear here. Start a note in a meeting, or import a call recording."
                         : "Nothing matches that yet.")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.muted)
                        .padding(.vertical, 12)
                } else {
                    ForEach(shown) { note in
                        NavigationLink(value: note.stage == .recording ? Route.recording(note.id) : Route.note(note.id)) {
                            NoteRow(note: note)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if note.stage != .recording {
                                Button("Delete", role: .destructive) { store.delete(note.id) }
                            }
                        }
                    }
                }

                DisclosureGroup(isExpanded: $showHowTo) {
                    HowTo().padding(.top, 10)
                } label: {
                    Label11(text: "Record a phone call")
                }
                .tint(Theme.muted)
                .padding(.top, 30)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 40)
        }
        .background(Theme.page)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Image("Wordmark")
                    .resizable()
                    .scaledToFit()
                    .frame(height: 24)
                    .accessibilityLabel("Captain")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.page, for: .navigationBar)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { result in
            if case .success(let url) = result, let id = store.importRecording(from: url) {
                path = [.note(id)]
            }
        }
    }

    private func startNote() {
        let (id, _) = store.createLiveNote()
        path = [.recording(id)]
    }
}

private struct NoteRow: View {
    let note: Note

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if !note.isLive {
                        Image(systemName: "phone").font(.system(size: 12)).foregroundStyle(Theme.muted)
                    }
                    Text(note.title)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                }
                Text(subtitle)
                    .font(.system(size: 14))
                    .foregroundStyle(note.stage == .failed ? Theme.rec : Theme.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            switch note.stage {
            case .recording:
                Text("Recording").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.rec)
            case .transcribing, .writingUp:
                ProgressView()
            default:
                Text(clock(note.durationSecs))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.muted)
                    .monospacedDigit()
            }
        }
        .padding(.vertical, 14)
        .contentShape(Rectangle())
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private var subtitle: String {
        switch note.stage {
        case .recording: return "In progress"
        case .transcribing: return "Transcribing…"
        case .writingUp: return "Writing it up…"
        case .failed: return note.error ?? "Something went wrong"
        case .done:
            let date = note.createdAt.formatted(.dateTime.month(.abbreviated).day().hour().minute())
            let snippet = note.snippet
            return snippet.isEmpty ? date : "\(date) · \(snippet)"
        }
    }
}

/// How to record a phone call and send it to Captain.
private struct HowTo: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Step(n: 1, text: "During a call, tap the record button at the top left of the call screen. Both sides hear that the call is being recorded.")
            Step(n: 2, text: "When the call ends, open the recording in Notes (it's in the Call Recordings folder).")
            Step(n: 3, text: "Tap the recording, then Share, then Captain. Captain transcribes it with each speaker labelled and writes it up.")
            Text("Needs iOS 18.1 or later. For a meeting in a room or on speaker, use Start a note instead.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.muted)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line))
    }
}

private struct Step: View {
    let n: Int
    let text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(n)")
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 22, height: 22)
                .background(Theme.chip, in: Circle())
            Text(text)
                .font(.system(size: 15))
                .foregroundStyle(Theme.soft)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
