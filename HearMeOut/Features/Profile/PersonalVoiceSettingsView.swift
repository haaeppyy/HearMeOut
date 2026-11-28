import AVFoundation
import SwiftUI

/// The "My Voice" settings surface: Personal Voice authorization and preview.
///
/// States map to `AuthorizationState`:
///   notDetermined   → enable button
///   denied          → explanation + open Settings
///   unsupported     → device / iOS does not support it
///   authorized, none → create-a-voice guide
///   authorized, voices → picker + preview
struct PersonalVoiceSettingsView: View {
    @ObservedObject private var service = PersonalVoiceService.shared
    @ObservedObject private var speech = SpeechManager.shared
    @AppStorage("personalVoiceIdentifier") private var savedVoiceIdentifier: String?

    private var selectedVoice: AVSpeechSynthesisVoice? {
        guard let id = savedVoiceIdentifier else { return nil }
        return service.personalVoices.first { $0.identifier == id }
    }

    var body: some View {
        Group {
            switch service.authorizationState {
            case .notDetermined: enableRow
            case .denied: deniedView
            case .unsupported: unsupportedView
            case .authorized: authorizedView
            }
        }
        .onAppear { service.refresh() }
    }

    // MARK: - notDetermined

    private var enableRow: some View {
        Button {
            Task { await service.requestAuthorization() }
        } label: {
            HStack(spacing: 10) {
                Text(String(localized: "personal.voice.enable.title", defaultValue: "Enable Personal Voice"))
                    .font(.system(size: 16))
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.blue)
        }
        .buttonStyle(.plain)
        .frame(minHeight: 57)
        .contentShape(Rectangle())
    }

    // MARK: - denied

    private var deniedView: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "personal.voice.denied.title", defaultValue: "Personal Voice not authorized"))
                .font(.system(size: 16, weight: .semibold))
            Text(String(localized: "personal.voice.denied.message", defaultValue: "HearMeOut can't speak in your voice until you allow it in Settings."))
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
            Button {
                if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(settingsURL)
                }
            } label: {
                Text(String(localized: "personal.voice.open.settings", defaultValue: "Open Settings"))
                    .font(.system(size: 16))
                    .foregroundStyle(.blue)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10)
    }

    // MARK: - unsupported

    private var unsupportedView: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "personal.voice.unsupported.title", defaultValue: "Personal Voice not available"))
                .font(.system(size: 16, weight: .semibold))
            Text(String(localized: "personal.voice.unsupported.message", defaultValue: "Your device or iOS version doesn't support Personal Voice."))
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10)
    }

    // MARK: - authorized

    private var authorizedView: some View {
        Group {
            if service.personalVoices.isEmpty {
                createGuideView
            } else {
                pickerView
            }
        }
    }

    private var createGuideView: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "personal.voice.create.title", defaultValue: "Create your Personal Voice"))
                .font(.system(size: 16, weight: .semibold))
            Text(String(localized: "personal.voice.create.message", defaultValue: "Set up a voice in Settings > Accessibility > Personal Voice, then come back here. Training can take a few hours."))
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10)
    }

    private var pickerView: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "personal.voice.choose.title", defaultValue: "Choose your voice"))
                .font(.system(size: 16, weight: .semibold))

            Picker(String(localized: "personal.voice.choose.title", defaultValue: "Choose your voice"),
                   selection: Binding<String>(
                       get: { savedVoiceIdentifier ?? "" },
                       set: { savedVoiceIdentifier = $0.isEmpty ? nil : $0 }
                   )) {
                ForEach(service.personalVoices, id: \.identifier) { voice in
                    Text(voice.name).tag(voice.identifier)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()

            HStack(spacing: 10) {
                Button {
                    speakPreview()
                } label: {
                    Label(
                        String(localized: "personal.voice.preview", defaultValue: "Preview"),
                        systemImage: "speaker.wave.2.fill"
                    )
                }
                .buttonStyle(.plain)
                .disabled(speech.isSpeaking)

                if speech.isUsingFallback {
                    Text(String(localized: "personal.voice.fallback", defaultValue: "Using system voice"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10)
    }

    private func speakPreview() {
        let voice = selectedVoice ?? service.personalVoices.first
        speech.speak("This is your Personal Voice.", voice: voice)
    }
}
