import Foundation

/// Captain's backend (the kazaa Supabase project) and Deepgram. The keys for
/// Deepgram and OpenAI never ship in the app: the backend hands out a
/// short-lived Deepgram token and runs the write-up itself.
enum Backend {
    static let supabaseURL = URL(string: "https://owmjaetntlnugtaelvkr.supabase.co")!
    /// Public by design: it only identifies the project to its functions.
    static let publishableKey = "sb_publishable_CefXaO3ZU7sUQ2fhIsxl-g_ne1k313q"
    /// The write-up runs in a second project (fillsign), whose secrets hold the OpenAI key.
    static let aiURL = URL(string: "https://qxicmbqqyedtggaowvrr.supabase.co")!
    static let aiPublishableKey = "sb_publishable_2DraoIRP7pOVEWa6syJeFQ_iA6qyw5M"

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static func function(_ name: String, ai: Bool = false) -> URLRequest {
        let base = ai ? aiURL : supabaseURL
        var request = URLRequest(url: base.appendingPathComponent("functions/v1/\(name)"))
        request.httpMethod = "POST"
        request.setValue(ai ? aiPublishableKey : publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return request
    }

    private static func errorMessage(_ data: Data, status: Int, fallback: String) -> String {
        if let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let error = body["error"] as? String {
            return error
        }
        return "\(fallback) (\(status))."
    }

    /// A Deepgram token good for about a minute: long enough to start an upload.
    static func deepgramToken() async throws -> String {
        var request = function("deepgram-token")
        request.httpBody = Data("{}".utf8)
        let (data, response) = try await send(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200,
              let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = body["accessToken"] as? String
        else {
            throw Failure(message: errorMessage(data, status: status, fallback: "Transcription is unavailable"))
        }
        return token
    }

    /// Transcribe a recording with speaker labels. Apple's call recordings
    /// put both sides in one track, so the voices are told apart by sound.
    static func transcribe(file: URL) async throws -> (segments: [Segment], durationSecs: Int) {
        let token = try await deepgramToken()
        var components = URLComponents(string: "https://api.deepgram.com/v1/listen")!
        components.queryItems = [
            URLQueryItem(name: "model", value: "nova-3"),
            URLQueryItem(name: "language", value: "en"),
            URLQueryItem(name: "smart_format", value: "true"),
            URLQueryItem(name: "punctuate", value: "true"),
            URLQueryItem(name: "diarize", value: "true"),
            URLQueryItem(name: "utterances", value: "true"),
        ]
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.timeoutInterval = 600
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(contentType(for: file), forHTTPHeaderField: "Content-Type")

        let (data, response) = try await URLSession.shared.upload(for: request, fromFile: file)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw Failure(message: "Deepgram couldn't transcribe this recording (\(status)).")
        }
        let decoded = try JSONDecoder().decode(DeepgramResponse.self, from: data)
        let segments = Self.segments(from: decoded.results.utterances ?? [])
        let duration = Int((decoded.metadata?.duration ?? 0).rounded())
        return (segments, duration)
    }

    /// Utterances to turns, joining a speaker's back-to-back utterances.
    static func segments(from utterances: [DeepgramResponse.Utterance]) -> [Segment] {
        var out: [Segment] = []
        for utterance in utterances.sorted(by: { $0.start < $1.start }) {
            let text = utterance.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let speaker = "Speaker \((utterance.speaker ?? 0) + 1)"
            if let last = out.last, last.speaker == speaker {
                out[out.count - 1].text += " " + text
            } else {
                out.append(Segment(speaker: speaker, startSecs: Int(utterance.start), text: text))
            }
        }
        return out
    }

    /// Ask the backend to write the meeting up from what was typed and said.
    static func writeUp(transcript: [Segment], myNotes: String = "", title: String = "") async throws -> Writeup {
        struct Body: Encodable {
            let title: String
            let myNotes: String
            let transcript: [Segment]
        }
        struct Reply: Decodable {
            let writeup: Writeup
        }
        var request = function("captain-writeup", ai: true)
        request.timeoutInterval = 300
        request.httpBody = try JSONEncoder().encode(Body(title: title, myNotes: myNotes, transcript: transcript))
        let (data, response) = try await send(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw Failure(message: errorMessage(data, status: status, fallback: "The write-up failed"))
        }
        return try JSONDecoder().decode(Reply.self, from: data).writeup
    }

    /// The answer to a question asked in the meeting, only from the transcript
    /// and the numbered past-note passages; `found` is false when they don't say.
    struct Answer: Decodable, Hashable {
        let found: Bool
        let answer: String
        let cited: [Int]
        let fromThisMeeting: Bool
    }

    static func answer(question: String, transcript: [Segment], hits: [Search.Hit]) async throws -> Answer {
        struct Source: Encodable { let title: String; let date: String; let text: String }
        struct Body: Encodable { let question: String; let transcript: [Segment]; let sources: [Source] }
        var request = function("captain-answer", ai: true)
        request.timeoutInterval = 60
        let sources = hits.map {
            Source(title: $0.noteTitle, date: $0.date.formatted(.dateTime.month(.abbreviated).day()), text: $0.text)
        }
        request.httpBody = try JSONEncoder().encode(Body(question: question, transcript: Array(transcript.suffix(60)), sources: sources))
        let (data, response) = try await send(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw Failure(message: errorMessage(data, status: status, fallback: "Answers failed"))
        }
        return try JSONDecoder().decode(Answer.self, from: data)
    }

    enum AssistMode: String {
        case assist, say, ask
        var label: String {
            switch self {
            case .assist: return "Assist"
            case .say: return "What should I say?"
            case .ask: return "Answer"
            }
        }
    }

    /// Live help, streamed: `onText` gets the whole answer so far as it arrives.
    static func assist(
        mode: AssistMode,
        question: String,
        myNotes: String,
        transcript: [Segment],
        onText: @escaping @MainActor (String) -> Void
    ) async throws {
        struct Body: Encodable { let mode: String; let question: String; let myNotes: String; let transcript: [Segment] }
        var request = function("captain-assist", ai: true)
        request.timeoutInterval = 120
        request.httpBody = try JSONEncoder().encode(
            Body(mode: mode.rawValue, question: question, myNotes: myNotes, transcript: Array(transcript.suffix(80)))
        )
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await URLSession.shared.bytes(for: request)
        } catch {
            throw Failure(message: "Can't reach Captain's server. Check your internet connection.")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status != 200 {
            var data = Data()
            for try await byte in bytes { data.append(byte) }
            throw Failure(message: errorMessage(data, status: status, fallback: "Live help failed"))
        }
        var text = ""
        for try await character in bytes.characters {
            text.append(character)
            let soFar = text
            await onText(soFar)
        }
    }

    private static func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await URLSession.shared.data(for: request)
        } catch {
            throw Failure(message: "Can't reach Captain's server. Check your internet connection.")
        }
    }

    private static func contentType(for file: URL) -> String {
        switch file.pathExtension.lowercased() {
        case "m4a", "mp4", "aac": return "audio/mp4"
        case "mp3": return "audio/mpeg"
        case "wav": return "audio/wav"
        case "caf": return "audio/x-caf"
        default: return "audio/*"
        }
    }
}

struct DeepgramResponse: Decodable {
    struct Metadata: Decodable {
        let duration: Double?
    }
    struct Utterance: Decodable {
        let start: Double
        let transcript: String
        let speaker: Int?
    }
    struct Results: Decodable {
        let utterances: [Utterance]?
    }
    let metadata: Metadata?
    let results: Results
}
