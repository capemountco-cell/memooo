import SwiftUI
import UniformTypeIdentifiers

/// The list of call notes, and how to get a call into Captain.
struct HomeView: View {
    @EnvironmentObject private var store: NoteStore
    @Binding var path: [String]
    @State private var importing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Label11(text: Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                    .padding(.bottom, 6)
                Text("CALLS")
                    .font(.system(size: 52, weight: .light))
                    .tracking(0.5)
                    .foregroundStyle(Theme.taupe)
                    .padding(.bottom, 24)

                Button {
                    importing = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "waveform")
                        Text("Import a recording").font(.system(size: 16, weight: .medium))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .foregroundStyle(Theme.buttonInk)
                    .background(Theme.button, in: RoundedRectangle(cornerRadius: 12))
                }
                .accessibilityHint("Pick an audio file to transcribe and write up")

                if let error = store.lastError {
                    Text(error)
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.rec)
                        .padding(.top, 12)
                }

                if store.notes.isEmpty {
                    HowTo().padding(.top, 28)
                } else {
                    Label11(text: "Recent")
                        .padding(.top, 32)
                        .padding(.bottom, 4)
                    ForEach(store.notes) { note in
                        NavigationLink(value: note.id) {
                            NoteRow(note: note)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Delete", role: .destructive) { store.delete(note.id) }
                        }
                    }
                    HowTo().padding(.top, 36)
                }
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
                path = [id]
            }
        }
    }
}

private struct NoteRow: View {
    let note: Note

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(note.title)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 14))
                    .foregroundStyle(note.stage == .failed ? Theme.rec : Theme.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if note.stage == .transcribing || note.stage == .writingUp {
                ProgressView()
            } else {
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
        case .transcribing: return "Transcribing…"
        case .writingUp: return "Writing it up…"
        case .failed: return note.error ?? "Something went wrong"
        case .done:
            let date = note.createdAt.formatted(.dateTime.month(.abbreviated).day().hour().minute())
            return "\(date) · \(note.speakers.count) speakers"
        }
    }
}

/// How to record a phone call and send it to Captain.
private struct HowTo: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label11(text: "Record a phone call")
            Step(n: 1, text: "During a call, tap the record button at the top left of the call screen. Both sides hear that the call is being recorded.")
            Step(n: 2, text: "When the call ends, open the recording in Notes (it's in the Call Recordings folder).")
            Step(n: 3, text: "Tap the recording, then Share, then Captain. Captain transcribes it with each speaker labelled and writes it up.")
            Text("Needs iOS 18.1 or later. Recordings from Voice Memos or Files work too.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.muted)
        }
        .padding(18)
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
