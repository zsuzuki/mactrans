import Foundation

struct RealtimeError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = "OpenAI: " + message }
}

struct RealtimeEvent: Decodable {
    let type: String
    let delta: String?
    let error: Failure?
    struct Failure: Decodable { let code: String? }

    static func decode(_ message: URLSessionWebSocketTask.Message) throws -> Self {
        let data: Data
        switch message {
        case .data(let bytes): data = bytes
        case .string(let text): data = Data(text.utf8)
        @unknown default: throw RealtimeError("Unexpected WebSocket message")
        }
        let event = try JSONDecoder().decode(Self.self, from: data)
        if event.type == "error" || event.type == "session.error" {
            // Server messages can include parts of credentials.
            throw RealtimeError(event.error?.code ?? "Session error. Check API access and target language.")
        }
        return event
    }
}

final class RealtimeAudio {
    private let converter = StreamingResampler(targetRate: 24_000)
    private var pending = Data()
    private let frameBytes = 4_800 * 2 // 200 ms of mono PCM16

    func append(_ samples: [Float], rate: Double) throws -> [Data] {
        pack(try converter.convert(samples, sampleRate: rate))
    }

    func finish() throws -> [Data] {
        var frames = pack(try converter.finish())
        if !pending.isEmpty { frames.append(pending); pending = Data() }
        return frames
    }

    private func pack(_ samples: [Float]) -> [Data] {
        let pcm = samples.map { value in
            Int16(clamping: Int(max(-1, min(1, value)) * 32768)).littleEndian
        }
        pcm.withUnsafeBytes { pending.append(contentsOf: $0) }
        var result = [Data]()
        while pending.count >= frameBytes {
            result.append(pending.prefix(frameBytes))
            pending.removeFirst(frameBytes)
        }
        return result
    }
}

protocol TranslationSocket: Sendable {
    var response: URLResponse? { get }
    func resume()
    func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?)
    func send(_ message: URLSessionWebSocketTask.Message) async throws
    func receive() async throws -> URLSessionWebSocketTask.Message
}

extension URLSessionWebSocketTask: TranslationSocket {}

@MainActor
final class RealtimeTranslation {
    private let socket: any TranslationSocket
    private let language: String
    private let audio = RealtimeAudio()
    private var closing = false
    private var timeout: Task<Void, Never>?
    private var timedOut = false

    init(key: String, target: String, makeSocket: (URLRequest) -> any TranslationSocket = {
        URLSession.shared.webSocketTask(with: $0)
    }) throws {
        let token = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw RealtimeError("Enter an API key in Settings.") }
        let name = target.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let codes = ["english":"en", "japanese":"ja", "chinese":"zh", "korean":"ko",
                     "日本語":"ja", "英語":"en", "中国語":"zh", "韓国語":"ko"]
        language = codes[name] ?? name
        guard language.wholeMatch(of: /[a-z]{2}/) != nil else {
            throw RealtimeError("Select a target in the menu or enter a two-letter language code.")
        }
        let url = URL(string: "wss://api.openai.com/v1/realtime/translations?model=gpt-realtime-translate")!
        var request = URLRequest(url: url)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        socket = makeSocket(request)
    }

    private func startTimeout() {
        timeout?.cancel()
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(20)) } catch { return }
            self?.timedOut = true
            self?.cancel()
        }
    }

    func cancel() {
        timeout?.cancel()
        socket.cancel(with: .goingAway, reason: nil)
    }

    func connect() async throws {
        startTimeout()
        defer { timeout?.cancel() }
        socket.resume()
        do {
            guard try await next().type == "session.created" else { throw RealtimeError("Session not created") }
            try await send(["type":"session.update", "session":["audio":[
                "input":["transcription":["model":"gpt-realtime-whisper"]],
                "output":["language":language]
            ]]])
            guard try await next().type == "session.updated" else { throw RealtimeError("Session not configured") }
        } catch {
            cancel()
            throw error
        }
    }

    private func send(_ object: [String: Any]) async throws {
        let bytes = try JSONSerialization.data(withJSONObject: object)
        try await socket.send(.string(String(decoding: bytes, as: UTF8.self)))
    }

    private func next() async throws -> RealtimeEvent {
        do { return try RealtimeEvent.decode(await socket.receive()) }
        catch {
            if timedOut { throw RealtimeError("Session timed out") }
            if let http = socket.response as? HTTPURLResponse, http.statusCode >= 400 {
                throw RealtimeError("HTTP \(http.statusCode). Check API key, project access and quota.")
            }
            throw error
        }
    }

    func listen(store: TranscriptStore) async throws {
        while true {
            let event = try await next()
            switch event.type {
            case "session.input_transcript.delta": store.appendRealtime(source: event.delta ?? "")
            case "session.output_transcript.delta": store.appendRealtime(translation: event.delta ?? "")
            case "session.closed":
                guard closing else { throw RealtimeError("Session ended unexpectedly") }
                return
            default: break // Caption mode does not play the returned audio.
            }
        }
    }

    private func sendFrames(_ frames: [Data]) async throws {
        for frame in frames {
            try await send(["type":"session.input_audio_buffer.append", "audio":frame.base64EncodedString()])
        }
    }

    func append(_ samples: [Float], rate: Double) async throws {
        try await sendFrames(audio.append(samples, rate: rate))
    }

    func finish() async throws {
        startTimeout()
        try await sendFrames(audio.finish())
        closing = true
        try await send(["type":"session.close"])
    }
}
