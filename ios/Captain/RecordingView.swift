import SwiftUI

/// A question heard in the meeting and what Captain found for it.
struct LiveAnswer: Identifiable, Hashable {
    enum State: Hashable {
        case looking
        case done(Backend.Answer, [Search.Hit])
        case failed(String)
    }
    let id = UUID()
    let speaker: String
    let startSecs: Int
    let question: String
    var state: State
}

/// Live help in progress: what was asked and the answer so far.
struct HelpState {
    var mode: Backend.AssistMode
    var question: String
    var text = ""
    var error: String?
}

/// The meeting in progress: live transcript, your notes, answers to questions
/// as they come up, and live help. Stopping writes the meeting up.
struct RecordingView: View {
    @EnvironmentObject private var store: NoteStore
    @Environment(\.dismiss) private var dismiss
    let noteID: String
    let audioURL: URL
    var onFinished: (String) -> Void

    @StateObject private var capture = LiveCapture()
    @State private var tab: Tab = .conversation
    @State private var myNotes = ""
    @State private var input = ""
    @State private var answers: [LiveAnswer] = []
    @State private var queue: [Segment] = []
    @State private var answering = false
    @State private var help: HelpState?
    @State private var helpTask: Task<Void, Never>?
    @State private var accumulated = 0
    @State private var startedAt: Date?
    @State private var now = Date()
    @FocusState private var notesFocused: Bool

    enum Tab { case conversation, notes }

    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var elapsed: Int {
        accumulated + (startedAt.map { Int(now.timeIntervalSince($0)) } ?? 0)
    }
    private var paused: Bool { capture.state == .paused }
    private var note: Note? { store.note(noteID) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Picker("View", selection: $tab) {
                Text("Conversation").tag(Tab.conversation)
                Text("My notes").tag(Tab.notes)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)

            if tab == .conversation {
                conversation
            } else {
                TextEditor(text: $myNotes)
                    .focused($notesFocused)
                    .font(.system(size: 17))
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 16)
                    .overlay(alignment: .topLeading) {
                        if myNotes.isEmpty {
                            Text("Type what matters to you. Captain adds the rest when you stop.")
                                .font(.system(size: 17))
                                .foregroundStyle(Theme.muted)
                                .padding(.horizontal, 21)
                                .padding(.top, 8)
                                .allowsHitTesting(false)
                        }
                    }
                    .onChange(of: myNotes) { _, text in store.setMyNotes(noteID, text) }
            }

            if let help { helpPanel(help) }
            bottomBar
        }
        .background(Theme.page)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .onReceive(ticker) { now = $0 }
        .task {
            // Coming back from a source opened in an answer card: carry on, don't restart.
            guard capture.state == .idle else { return }
            myNotes = note?.myNotes ?? ""
            capture.onSegments = { segments in
                store.appendSegments(noteID, segments)
                for segment in segments where Search.isQuestion(segment.text) {
                    queue.append(segment)
                }
                answerNext()
            }
            await begin()
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(paused ? Theme.muted : Theme.rec)
                .frame(width: 9, height: 9)
            Text(clock(elapsed))
                .font(.system(size: 20, weight: .medium))
                .monospacedDigit()
            Text(statusText)
                .font(.system(size: 13))
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
            Spacer()
            Button {
                paused ? resume() : pause()
            } label: {
                Image(systemName: paused ? "play.fill" : "pause.fill")
                    .frame(width: 44, height: 44)
                    .background(Theme.chip, in: Circle())
            }
            .accessibilityLabel(paused ? "Resume" : "Pause")
            Button(action: stop) {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(Theme.rec).frame(width: 10, height: 10)
                    Text("Stop").font(.system(size: 16, weight: .medium))
                }
                .padding(.horizontal, 16)
                .frame(height: 44)
                .foregroundStyle(Theme.buttonInk)
                .background(Theme.button, in: Capsule())
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    private var statusText: String {
        switch capture.state {
        case .idle, .connecting: return "Connecting…"
        case .live: return "Listening"
        case .paused: return "Paused"
        case .failed(let message): return message
        }
    }

    // MARK: Conversation

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Waveform(levels: capture.levels)
                        .frame(height: 28)
                        .padding(.bottom, 4)
                    if case .failed(let message) = capture.state {
                        Text(message).font(.system(size: 15)).foregroundStyle(Theme.rec)
                    }
                    let lines = note?.transcript ?? []
                    if lines.isEmpty && capture.interim.isEmpty {
                        Text("Listening… When someone asks a question, the answer and its source appear right under it. Captain hears what the microphone hears: the room, or a call on speaker.")
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        let next = index + 1 < lines.count ? lines[index + 1].startSecs : Int.max
                        let found = answers.filter {
                            $0.speaker == line.speaker && $0.startSecs >= line.startSecs && $0.startSecs < next
                        }
                        Bubble(segment: line, isQuestion: !found.isEmpty)
                        ForEach(found) { answer in
                            AnswerCard(answer: answer, notes: store.notes) { question in
                                askHelp(.ask, question: question)
                            } onDismiss: {
                                answers.removeAll { $0.id == answer.id }
                            }
                        }
                    }
                    if !capture.interim.isEmpty {
                        Text(capture.interim)
                            .font(.system(size: 16))
                            .italic()
                            .foregroundStyle(Theme.muted)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(Theme.chip.opacity(0.6), in: RoundedRectangle(cornerRadius: 16))
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            }
            .onChange(of: note?.transcript.count) { _, _ in withAnimation { proxy.scrollTo("end") } }
            .onChange(of: capture.interim) { _, _ in proxy.scrollTo("end") }
            .onChange(of: answers) { _, _ in withAnimation { proxy.scrollTo("end") } }
        }
    }

    // MARK: Help

    private func helpPanel(_ help: HelpState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label11(text: help.question.isEmpty ? help.mode.label : "\(help.mode.label): \(help.question)")
                    .lineLimit(1)
                Spacer()
                Button {
                    helpTask?.cancel()
                    self.help = nil
                } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).frame(width: 32, height: 32)
                }
                .accessibilityLabel("Close")
            }
            ScrollView {
                if let error = help.error {
                    Text(error).font(.system(size: 15)).foregroundStyle(Theme.rec)
                } else {
                    Text(help.text.isEmpty ? "Thinking…" : help.text)
                        .font(.system(size: 16))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            }
            .frame(maxHeight: 180)
        }
        .foregroundStyle(Theme.ink)
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private var bottomBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Chip(title: "Assist", systemImage: "sparkles") { askHelp(.assist) }
                Chip(title: "What should I say?", systemImage: nil) { askHelp(.say) }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                TextField("Ask a question, or add a note", text: $input)
                    .font(.system(size: 16))
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(Theme.chip, in: RoundedRectangle(cornerRadius: 12))
                    .submitLabel(.send)
                    .onSubmit(sendQuestion)
                Button(action: addNote) {
                    Text("+ Note").font(.system(size: 15, weight: .medium)).padding(.horizontal, 12).frame(height: 44)
                        .background(Theme.chip, in: RoundedRectangle(cornerRadius: 12))
                }
                .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
                Button(action: sendQuestion) {
                    Image(systemName: "arrow.up").font(.system(size: 16, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .foregroundStyle(Theme.buttonInk)
                        .background(Theme.button, in: Circle())
                }
                .accessibilityLabel("Ask")
                .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background(Theme.page)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    // MARK: Actions

    private func begin() async {
        startedAt = Date()
        await capture.start(recordingTo: audioURL, elapsedSecs: accumulated)
    }

    private func pause() {
        accumulated = elapsed
        startedAt = nil
        capture.pause()
    }

    private func resume() {
        Task { await begin() }
    }

    private func stop() {
        let duration = elapsed
        capture.finish()
        helpTask?.cancel()
        store.setMyNotes(noteID, myNotes)
        store.finishLive(noteID, durationSecs: duration)
        onFinished(noteID)
    }

    private func addNote() {
        let line = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return }
        myNotes = myNotes.isEmpty ? line : myNotes.trimmingCharacters(in: .newlines) + "\n" + line
        input = ""
    }

    private func sendQuestion() {
        let question = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        input = ""
        askHelp(.ask, question: question)
    }

    private func askHelp(_ mode: Backend.AssistMode, question: String = "") {
        helpTask?.cancel()
        help = HelpState(mode: mode, question: question)
        let transcript = note?.transcript ?? []
        let notes = myNotes
        helpTask = Task {
            do {
                try await Backend.assist(mode: mode, question: question, myNotes: notes, transcript: transcript) { text in
                    if help?.mode == mode, help?.question == question { help?.text = text }
                }
            } catch {
                if !Task.isCancelled { help?.error = error.localizedDescription }
            }
        }
    }

    /// Look up the newest waiting question: past notes on the phone first,
    /// then the backend, which answers only from those and the meeting so far.
    private func answerNext() {
        guard !answering, let segment = queue.popLast() else { return }
        // Questions left waiting a minute and a half have passed.
        if elapsed - segment.startSecs > 90 {
            queue.removeAll()
            return
        }
        answering = true
        let question = Search.questionOf(segment.text)
        var item = LiveAnswer(speaker: segment.speaker, startSecs: segment.startSecs, question: question, state: .looking)
        answers.append(item)
        let hits = Search.search(store.notes, question: question, excluding: noteID)
        let transcript = note?.transcript ?? []
        Task {
            do {
                let answer = try await Backend.answer(question: question, transcript: transcript, hits: hits)
                item.state = .done(answer, hits)
            } catch {
                item.state = .failed(error.localizedDescription)
            }
            if let index = answers.firstIndex(where: { $0.id == item.id }) { answers[index] = item }
            answering = false
            answerNext()
        }
    }
}

// MARK: - Pieces

private struct Bubble: View {
    let segment: Segment
    let isQuestion: Bool

    var body: some View {
        let tone = Theme.speaker(segment.speaker)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(segment.speaker).font(.system(size: 12, weight: .semibold)).foregroundStyle(tone.ink)
                Text(clock(segment.startSecs)).font(.system(size: 11)).foregroundStyle(Theme.muted).monospacedDigit()
                if isQuestion {
                    Text("QUESTION")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.8)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color(hex: 0xE8DCCB), in: Capsule())
                        .foregroundStyle(Theme.ink)
                }
            }
            Text(segment.text)
                .font(.system(size: 16))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(isQuestion ? Color(hex: 0xF3ECE0) : tone.tint, in: RoundedRectangle(cornerRadius: 16))
                .overlay {
                    if isQuestion {
                        RoundedRectangle(cornerRadius: 16).stroke(Color(hex: 0xD9C7A8))
                    }
                }
                .textSelection(.enabled)
        }
    }
}

/// The answer under a question: the answer with numbered sources you can
/// open, or "Nothing certain found" when the sources don't say.
struct AnswerCard: View {
    let answer: LiveAnswer
    let notes: [Note]
    var onAskAnyway: (String) -> Void
    var onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch answer.state {
            case .looking:
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Looking in this meeting and your notes…").font(.system(size: 14)).foregroundStyle(Theme.muted)
                }
            case .failed(let message):
                Text(message).font(.system(size: 14)).foregroundStyle(Theme.rec)
                Button("Dismiss", action: onDismiss).font(.system(size: 14, weight: .medium))
            case .done(let result, let hits):
                if result.found {
                    Label11(text: result.cited.isEmpty ? "Answer from this meeting" : "Answer from your meetings")
                    citedText(result.answer)
                    let sources = result.cited.compactMap { n in n <= hits.count ? (n, hits[n - 1]) : nil }
                    if !sources.isEmpty || result.fromThisMeeting {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(sources, id: \.0) { n, hit in
                                NavigationLink(value: Route.note(hit.noteID)) {
                                    HStack(spacing: 7) {
                                        Text("\(n)")
                                            .font(.system(size: 11, weight: .semibold))
                                            .frame(width: 20, height: 20)
                                            .background(Theme.card, in: Circle())
                                        Text("\(hit.date.formatted(.dateTime.month(.abbreviated).day())) · \(hit.noteTitle)")
                                            .font(.system(size: 13, weight: .medium))
                                            .lineLimit(1)
                                    }
                                    .padding(.leading, 5)
                                    .padding(.trailing, 10)
                                    .frame(height: 30)
                                    .background(Theme.chip, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            if result.fromThisMeeting {
                                Text("Earlier in this meeting")
                                    .font(.system(size: 13, weight: .medium))
                                    .padding(.horizontal, 10)
                                    .frame(height: 30)
                                    .background(Theme.chip, in: Capsule())
                            }
                        }
                    }
                } else {
                    Text("Nothing certain found").font(.system(size: 15, weight: .semibold))
                    Text("This meeting and your past notes don't say, so Captain won't guess.")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.muted)
                    HStack(spacing: 8) {
                        Button("Ask anyway") { onAskAnyway(answer.question) }
                            .font(.system(size: 14, weight: .medium))
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .background(Theme.chip, in: Capsule())
                        Button("Dismiss", action: onDismiss)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.muted)
                    }
                }
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line))
        .padding(.leading, 16)
    }

    private func citedText(_ text: String) -> some View {
        Search.citationParts(text).reduce(Text("")) { result, part in
            part.refs.reduce(result + Text(part.text)) { line, n in
                line + Text("\(n)").font(.system(size: 10, weight: .bold)).baselineOffset(6).foregroundColor(Theme.taupe)
            }
        }
        .font(.system(size: 15))
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct Chip: View {
    let title: String
    let systemImage: String?
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage { Image(systemName: systemImage) }
                Text(title)
            }
            .font(.system(size: 14, weight: .medium))
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(Theme.chip, in: Capsule())
        }
    }
}

/// The microphone level as a row of bars.
struct Waveform: View {
    let levels: [Float]
    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                Capsule()
                    .fill(Theme.taupe.opacity(0.75))
                    .frame(width: 3, height: max(3, CGFloat(level) * 28))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.linear(duration: 0.1), value: levels)
        .accessibilityHidden(true)
    }
}
