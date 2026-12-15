import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var preferences: AppPreferences

    var body: some View {
        Form {
            Section("Audio Input") {
                Picker("Input", selection: $preferences.audioInputSource) {
                    ForEach(AudioInputSource.allCases) { source in
                        Text(source.title).tag(source)
                    }
                }
                .disabled(!model.canChangeAudioSource)
                Text("System Audio captures sound from other apps without using the microphone. Allow MacTrans in Privacy & Security > Screen & System Audio Recording when prompted. Stop recording before changing the input.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Translation") {
                Picker("Engine", selection: $preferences.useOpenAI) {
                    Text("whisper.cpp + LM Studio").tag(false)
                    Text("OpenAI Realtime").tag(true)
                }
                if preferences.useOpenAI {
                    SecureField("OpenAI API key", text: $preferences.openAIKey)
                    Text("Sends audio including silence to OpenAI while recording. API charges apply. Source is detected automatically. Captions only, no speech playback.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(!model.canChangeAudioSource)

            Section("Languages") {
                TextField("Source language", text: $preferences.sourceLanguage)
                    .disabled(preferences.useOpenAI)
                TextField("Target language", text: $preferences.targetLanguage)
                    .disabled(preferences.useOpenAI && !model.canChangeAudioSource)
            }

            Section("LM Studio") {
                TextField("Chat completions URL", text: $preferences.lmStudioBaseURL)
                    .textFieldStyle(.roundedBorder)
                TextField("Model", text: $preferences.lmStudioModel)
                    .textFieldStyle(.roundedBorder)
                SecureField("API token", text: $preferences.lmStudioAPIKey)
                    .textFieldStyle(.roundedBorder)
                Picker("Thinking", selection: $preferences.lmStudioReasoningEffort) {
                    Text("Off").tag("none")
                    Text("Low").tag("low")
                    Text("Medium").tag("medium")
                    Text("High").tag("high")
                    Text("Server Default").tag("default")
                }
                .disabled(PLaMoTranslation.matches(preferences.lmStudioModel))
                if PLaMoTranslation.matches(preferences.lmStudioModel) {
                    Text("PLaMo 3 Translate mode: translation only; Thinking is not used. Language names such as English / Japanese or codes such as en / ja are supported. The URL switches to Completions automatically.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if !preferences.useOpenAI {
                SpeechSettingsView(model: model, preferences: preferences, speech: model.speech)

                Section("whisper.cpp") {
                    HStack {
                        TextField("Model path", text: $preferences.whisperModelPath)
                            .textFieldStyle(.roundedBorder)
                        Button("Choose...") {
                            chooseWhisperModel()
                        }
                    }
                }

                Section("Chunking") {
                    Picker("Mode", selection: $preferences.chunkingMode) {
                        Text("Fast").tag("fast")
                        Text("Balanced").tag("balanced")
                        Text("Stable").tag("stable")
                    }

                    HStack {
                        Text("Stable phrase delay")
                        Slider(value: $preferences.chunkTimeoutSeconds, in: 0.8...8.0, step: 0.2)
                        Text("\(preferences.chunkTimeoutSeconds, specifier: "%.1f")s")
                            .frame(width: 44, alignment: .trailing)
                    }

                    Stepper("Max characters: \(preferences.maxChunkCharacters)", value: $preferences.maxChunkCharacters, in: 60...800, step: 20)
                    Text("Speech pauses finish a phrase automatically. During continuous speech, only stable words are committed; the delay never forces an unstable ending.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .padding(20)
    }

    private func chooseWhisperModel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = "Choose whisper.cpp model"
        panel.message = "Select a ggml whisper.cpp model file."
        if panel.runModal() == .OK, let url = panel.url {
            preferences.whisperModelPath = url.path
        }
    }
}
