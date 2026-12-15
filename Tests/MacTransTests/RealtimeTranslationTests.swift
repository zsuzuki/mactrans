import Foundation
import XCTest
@testable import MacTrans

private actor MockSocket: TranslationSocket {
    nonisolated var response: URLResponse? { nil }
    nonisolated func resume() {}
    nonisolated func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {}
    private(set) var sent: [String] = []
    private var events = [
        #"{"type":"session.created"}"#,
        #"{"type":"session.updated"}"#,
        #"{"type":"session.input_transcript.delta","delta":"Hi"}"#,
        #"{"type":"session.output_audio.delta","delta":"AA=="}"#,
        #"{"type":"session.output_transcript.delta","delta":"こんにちは"}"#,
        #"{"type":"session.output_transcript.delta","delta":"。"}"#,
        #"{"type":"session.closed"}"#
    ]
    func receive() async throws -> URLSessionWebSocketTask.Message {
        guard !events.isEmpty else { throw RealtimeError("Read past close") }
        return .string(events.removeFirst())
    }
    func send(_ message: URLSessionWebSocketTask.Message) async throws {
        guard case .string(let text) = message else { throw RealtimeError("Expected JSON") }
        sent.append(text)
    }
}

@MainActor
final class RealtimeTranslationTests: XCTestCase {
    func testSessionAndTrailingDeltas() async throws {
        let mock = MockSocket()
        let client = try RealtimeTranslation(key: "test", target: "Japanese") { request in
            XCTAssertEqual(request.url?.host, "api.openai.com")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test")
            return mock
        }
        let store = TranscriptStore()
        try await client.connect()
        try await client.append(Array(repeating: 0, count: 4801), rate: 24000)
        try await client.finish()
        try await client.listen(store: store)
        store.finishRealtime()
        XCTAssertEqual(store.exportText(), "Hi\nこんにちは。")
        XCTAssertEqual(store.segments.last?.state, .translated)
        let sent = await mock.sent
        let messages = try sent.map { try JSONSerialization.jsonObject(with: Data($0.utf8)) as! [String: Any] }
        XCTAssertEqual(messages.compactMap { $0["type"] as? String }, [
            "session.update", "session.input_audio_buffer.append", "session.input_audio_buffer.append", "session.close"
        ])
        XCTAssertTrue(sent.first?.contains(#""language":"ja""#) == true)
        XCTAssertTrue(sent.first?.contains("gpt-realtime-whisper") == true)
        XCTAssertEqual(messages.compactMap { ($0["audio"] as? String).flatMap { Data(base64Encoded: $0)?.count } }, [9600, 2])
    }

    func testPCMAndRateConversion() throws {
        let audio = RealtimeAudio()
        XCTAssertTrue(try audio.append([-2, 0, 1], rate: 24000).isEmpty)
        XCTAssertEqual(try audio.finish(), [Data([0,128,0,0,255,127])])
        let resampled = RealtimeAudio()
        var frames = [Data]()
        for _ in 0..<50 { frames += try resampled.append(Array(repeating: 0, count: 960), rate: 48000) }
        frames += try resampled.finish()
        XCTAssertEqual(frames.map(\.count), Array(repeating: 9600, count: 5))
    }

    func testConfigurationAndErrors() {
        XCTAssertThrowsError(try RealtimeTranslation(key: " ", target: "Japanese"))
        XCTAssertThrowsError(try RealtimeTranslation(key: "test", target: "Auto"))
        XCTAssertThrowsError(try RealtimeEvent.decode(.string(#"{"type":"error","error":{"code":"invalid_api_key","message":"secret"}}"#))) {
            XCTAssertEqual($0.localizedDescription, "OpenAI: invalid_api_key")
        }
    }
}
