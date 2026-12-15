import AppKit
import SwiftUI

struct MenuBarView: View {
    @Environment(\.openSettings) private var openSettings
    @ObservedObject var model: AppModel
    @ObservedObject var preferences: AppPreferences

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.statusText)
                .font(.headline)

            if let lastError = model.lastError {
                Text(lastError)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }

            Divider()

            Picker("Audio Input", selection: $preferences.audioInputSource) {
                ForEach(AudioInputSource.allCases) { source in
                    Text(source.title).tag(source)
                }
            }
            .disabled(!model.canChangeAudioSource)

            if preferences.useOpenAI {
                Text("OpenAI Realtime · Auto source")
            } else {
                Picker("Source", selection: sourceLanguageBinding) {
                    Text("English").tag("English")
                    Text("Japanese").tag("Japanese")
                    Text("Chinese").tag("Chinese")
                    Text("Korean").tag("Korean")
                    Text("Auto").tag("Auto")
                }
            }
            Picker("Target", selection: targetLanguageBinding) {
                Text("Japanese").tag("Japanese")
                Text("English").tag("English")
                Text("Chinese").tag("Chinese")
                Text("Korean").tag("Korean")
            }
            .disabled(preferences.useOpenAI && !model.canChangeAudioSource)

            if !preferences.useOpenAI {
                Divider()

                Text("Whisper model: \(model.whisperModelDisplayName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Button("Choose Whisper Model...") {
                    model.chooseWhisperModel()
                }
            }
            Divider()

            Button(model.isRecording ? "Stop Recording" : "Start Recording") {
                model.toggleRecording()
            }
            .keyboardShortcut("r")
            .disabled(model.isStarting || model.isFinishing)

            Button(model.isOverlayVisible ? "Hide Overlay" : "Show Overlay") {
                model.toggleOverlay()
            }

            Button("Save Transcript...") {
                model.saveTranscript()
            }
            .keyboardShortcut("s")

            Button("Clear Transcript") {
                model.clearTranscript()
            }

            Divider()

            if !preferences.useOpenAI {
                SpeechMenuView(model: model, preferences: preferences, speech: model.speech)

                Divider()
            }
            Button("Settings...") {
                // Let the menu dismiss before taking focus from the previous app.
                // Accessory apps aren't activated by opening their Settings scene.
                DispatchQueue.main.async {
                    NSApp.activate(ignoringOtherApps: true)
                    openSettings()
                }
            }

            Button("Quit MacTrans") {
                NSApp.terminate(nil)
            }
            .keyboardShortcut("q")
        }
        .padding(.vertical, 6)
        .frame(width: 260)
    }

    private var sourceLanguageBinding: Binding<String> {
        Binding {
            model.preferences.sourceLanguage
        } set: {
            model.preferences.sourceLanguage = $0
        }
    }

    private var targetLanguageBinding: Binding<String> {
        Binding {
            model.preferences.targetLanguage
        } set: {
            model.preferences.targetLanguage = $0
        }
    }
}
