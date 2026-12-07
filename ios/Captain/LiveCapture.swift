import AVFoundation
import Foundation

/// Records a meeting through the iPhone's microphone and transcribes it live
/// with Deepgram, the same way the Mac app does. It also keeps the audio as an
/// .m4a on the phone so the note can be played back later.
///
/// iOS doesn't let any app hear another app's audio, so this hears what the
/// microphone hears: everyone in the room, or a call on speaker.
@MainActor
final class LiveCapture: ObservableObject {
    enum State: Equatable {
        case idle
        case connecting
        case live
        case paused
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var level: Float = 0
    @Published private(set) var levels: [Float] = Array(repeating: 0, count: 32)
    /// Words being said right now, not yet final.
    @Published private(set) var interim = ""

    /// Finished lines, with times counted from the start of the recording.
    var onSegments: (([Segment]) -> Void)?

    private let engine = AVAudioEngine()
    private var socket: URLSessionWebSocketTask?
    private var file: AVAudioFile?
    private var offsetSecs = 0
    private var reconnects = 0
    private var stopped = true
    private var keepAlive: Timer?

    /// Start (or resume) listening. `elapsedSecs` is how far into the meeting this
    /// stretch begins, so timestamps line up across pauses.
    func start(recordingTo url: URL, elapsedSecs: Int) async {
        stopped = false
        offsetSecs = elapsedSecs
        state = .connecting
        guard await Self.microphoneAllowed() else {
            state = .failed("Captain needs the microphone. Turn it on in Settings › Captain.")
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            // Plain recording mode: voice processing smears consonants, and
            // Deepgram handles room noise better than processed speech.
            try session.setCategory(.playAndRecord, mode: .default, options: [.allowBluetooth, .defaultToSpeaker, .mixWithOthers])
            try session.setActive(true)
        } catch {
            state = .failed("The microphone couldn't start: \(error.localizedDescription)")
            return
        }

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else {
            state = .failed("No microphone is available.")
            return
        }
        if file == nil {
            file = try? AVAudioFile(
                forWriting: url,
                settings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: format.sampleRate,
                    AVNumberOfChannelsKey: 1,
                    AVEncoderBitRateKey: 64_000,
                ],
                commonFormat: .pcmFormatFloat32,
                interleaved: false
            )
        }

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            guard let channel = buffer.floatChannelData?[0] else { return }
            let frames = Int(buffer.frameLength)
            // 16-bit little-endian PCM, first channel, for Deepgram.
            var pcm = Data(count: frames * 2)
            var sum: Float = 0
            pcm.withUnsafeMutableBytes { raw in
                let out = raw.bindMemory(to: Int16.self)
                for i in 0..<frames {
                    let sample = max(-1, min(1, channel[i]))
                    sum += sample * sample
                    out[i] = Int16(sample < 0 ? sample * 32768 : sample * 32767).littleEndian
                }
            }
            let rms = sqrt(sum / Float(max(frames, 1)))
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.socket?.send(.data(pcm)) { _ in }
                self.writeToFile(buffer)
                self.level = min(1, rms * 4)
                self.levels = Array(self.levels.dropFirst()) + [self.level]
            }
        }

        do {
            engine.prepare()
            try engine.start()
        } catch {
            state = .failed("The microphone couldn't start: \(error.localizedDescription)")
            return
        }
        await connect(sampleRate: Int(format.sampleRate))
    }

    /// Stop listening for now; `start` again resumes into the same recording.
    func pause() {
        stopListening()
        state = .paused
    }

    /// Stop for good and close the recording file.
    func finish() {
        stopListening()
        file = nil
        state = .idle
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func stopListening() {
        stopped = true
        keepAlive?.invalidate()
        keepAlive = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        if let socket {
            // Ask Deepgram to finish the last words before closing.
            socket.send(.string(#"{"type":"CloseStream"}"#)) { _ in }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { socket.cancel(with: .normalClosure, reason: nil) }
        }
        socket = nil
        interim = ""
        levels = Array(repeating: 0, count: levels.count)
        level = 0
    }

    private func writeToFile(_ buffer: AVAudioPCMBuffer) {
        guard let file else { return }
        if buffer.format.channelCount == 1 {
            try? file.write(from: buffer)
        } else if let mono = AVAudioPCMBuffer(
            pcmFormat: AVAudioFormat(standardFormatWithSampleRate: buffer.format.sampleRate, channels: 1)!,
            frameCapacity: buffer.frameLength
        ), let source = buffer.floatChannelData?[0], let target = mono.floatChannelData?[0] {
            mono.frameLength = buffer.frameLength
            target.update(from: source, count: Int(buffer.frameLength))
            try? file.write(from: mono)
        }
    }

    private func connect(sampleRate: Int) async {
        let token: String
        do {
            token = try await Backend.deepgramToken()
        } catch {
            retry(sampleRate: sampleRate, after: error)
            return
        }
        guard !stopped else { return }
        var components = URLComponents(string: "wss://api.deepgram.com/v1/listen")!
        components.queryItems = [
            .init(name: "model", value: "nova-3"),
            .init(name: "language", value: "en"),
            .init(name: "smart_format", value: "true"),
            .init(name: "punctuate", value: "true"),
            .init(name: "diarize", value: "true"),
            .init(name: "interim_results", value: "true"),
            .init(name: "endpointing", value: "300"),
            .init(name: "encoding", value: "linear16"),
            .init(name: "sample_rate", value: String(sampleRate)),
            .init(name: "channels", value: "1"),
        ]
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let task = URLSession.shared.webSocketTask(with: request)
        socket = task
        task.resume()
        state = .live
        reconnects = 0
        // Deepgram closes a stream that hears nothing for 10 s; keep it open.
        keepAlive = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak task] _ in
            task?.send(.string(#"{"type":"KeepAlive"}"#)) { _ in }
        }
        receive(on: task, sampleRate: sampleRate, offset: offsetSecs)
    }

    private func receive(on task: URLSessionWebSocketTask, sampleRate: Int, offset: Int) {
        task.receive { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self, self.socket === task else { return }
                switch result {
                case .success(.string(let text)):
                    self.handle(text, offset: offset)
                    self.receive(on: task, sampleRate: sampleRate, offset: offset)
                case .success:
                    self.receive(on: task, sampleRate: sampleRate, offset: offset)
                case .failure(let error):
                    self.socket = nil
                    self.retry(sampleRate: sampleRate, after: error)
                }
            }
        }
    }

    private func retry(sampleRate: Int, after error: Error) {
        guard !stopped else { return }
        if reconnects >= 5 {
            state = .failed("Lost the connection to transcription. Your notes are still being saved.")
            return
        }
        reconnects += 1
        state = .connecting
        let delay = Double(reconnects)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, !self.stopped else { return }
            Task { await self.connect(sampleRate: sampleRate) }
        }
    }

    private struct Message: Decodable {
        struct Word: Decodable {
            let word: String
            let punctuated_word: String?
            let start: Double
            let speaker: Int?
        }
        struct Alternative: Decodable {
            let transcript: String?
            let words: [Word]?
        }
        struct Channel: Decodable {
            let alternatives: [Alternative]?
        }
        let type: String?
        let is_final: Bool?
        let channel: Channel?
    }

    private func handle(_ text: String, offset: Int) {
        guard let data = text.data(using: .utf8),
              let message = try? JSONDecoder().decode(Message.self, from: data),
              message.type == "Results",
              let alternative = message.channel?.alternatives?.first
        else { return }
        let transcript = (alternative.transcript ?? "").trimmingCharacters(in: .whitespaces)
        guard !transcript.isEmpty else { return }
        guard message.is_final == true else {
            interim = transcript
            return
        }
        interim = ""
        var segments: [Segment] = []
        for word in alternative.words ?? [] {
            let speaker = "Speaker \((word.speaker ?? 0) + 1)"
            let token = word.punctuated_word ?? word.word
            if let last = segments.last, last.speaker == speaker {
                segments[segments.count - 1].text += " " + token
            } else {
                segments.append(Segment(speaker: speaker, startSecs: offset + Int(word.start), text: token))
            }
        }
        if segments.isEmpty {
            segments = [Segment(speaker: "Speaker 1", startSecs: offset, text: transcript)]
        }
        onSegments?(segments)
    }

    private static func microphoneAllowed() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { continuation.resume(returning: $0) }
        }
    }
}
