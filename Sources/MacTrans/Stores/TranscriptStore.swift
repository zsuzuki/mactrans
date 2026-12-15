import Foundation

@MainActor
final class TranscriptStore: ObservableObject {
    @Published private(set) var segments: [TranscriptSegment] = []

    private(set) var sessionURL: URL

    init() {
        sessionURL = Self.makeSessionURL()
        writeSnapshot()
    }

    func resetSession() {
        segments.removeAll()
        sessionURL = Self.makeSessionURL()
        writeSnapshot()
    }

    // Source and target deltas have independent timing and no sentence IDs.
    // Group by arrival, keeping both streams in order without assuming alignment.
    func appendRealtime(source: String = "", translation: String = "") {
        guard !source.isEmpty || !translation.isEmpty else { return }
        var row = segments.last.flatMap { $0.state == .transcribing ? $0 : nil }
            ?? TranscriptSegment(sourceText: "", state: .transcribing)
        row.sourceText += source
        row.translatedText += translation
        let text = row.translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count >= 240 || row.sourceText.count >= 500 ||
            (text.count >= 45 && text.last.map { "。！？.!?".contains($0) } == true) {
            row.state = .translated
        }
        if segments.last?.id == row.id { segments[segments.count - 1] = row }
        else { segments.append(row) }
        if row.state == .translated { writeSnapshot() }
    }

    func finishRealtime() {
        guard segments.last?.state == .transcribing else { return }
        segments[segments.count - 1].state = .translated
        writeSnapshot()
    }

    func appendPending(sourceText: String) -> UUID {
        let segment = TranscriptSegment(sourceText: sourceText, translatedText: "...", state: .translating)
        segments.append(segment)
        writeSnapshot()
        return segment.id
    }

    func updatePartial(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            removePartial()
            return
        }

        if let index = segments.firstIndex(where: { $0.state == .partial }) {
            segments[index].sourceText = trimmed
            segments[index].translatedText = "..."
        } else {
            segments.append(TranscriptSegment(sourceText: trimmed, translatedText: "...", state: .partial))
        }
        writeSnapshot()
    }

    func removePartial() {
        segments.removeAll { $0.state == .partial }
        writeSnapshot()
    }

    func markTranslated(id: UUID, translatedText: String) {
        guard let index = segments.firstIndex(where: { $0.id == id }) else { return }
        segments[index].translatedText = translatedText
        segments[index].state = .translated
        segments[index].errorMessage = nil
        writeSnapshot()
    }

    func markFailed(id: UUID, message: String) {
        guard let index = segments.firstIndex(where: { $0.id == id }) else { return }
        segments[index].translatedText = "..."
        segments[index].state = .failed
        segments[index].errorMessage = message
        writeSnapshot()
    }

    func exportText() -> String {
        segments
            .filter { $0.state != .partial }
            .map { segment in
                let translated = segment.translatedText.isEmpty ? "..." : segment.translatedText
                return "\(segment.sourceText)\n\(translated)"
            }
            .joined(separator: "\n\n")
    }

    func writeSnapshot() {
        try? exportText().write(to: sessionURL, atomically: true, encoding: .utf8)
    }

    private static func makeSessionURL() -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("MacTrans", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let formatter = ISO8601DateFormatter()
        let filename = "transcript-\(formatter.string(from: Date()).replacingOccurrences(of: ":", with: "-")).txt"
        return directory.appendingPathComponent(filename)
    }
}
