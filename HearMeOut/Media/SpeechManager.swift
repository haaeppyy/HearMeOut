import AVFoundation
import Combine
import Foundation

/// Drives in-app text-to-speech playback.
///
/// Reuses the app's shared `TTSService` — and therefore its single
/// `AVSpeechSynthesizer` — so the synthesizer is never created as a throwaway
/// per-utterance instance and cut off mid-way. Used for Personal Voice
/// playback outside of an active call; the call pipeline
/// (`TTSService` → `AgoraPushSink`) is untouched.
@MainActor
final class SpeechManager: ObservableObject {
    static let shared = SpeechManager()

    @Published private(set) var isSpeaking = false
    /// True when the last `speak` fell back to the system default voice
    /// (no voice selected, or Personal Voice not authorized).
    @Published private(set) var isUsingFallback = false

    private let tts: TTSService
    private var cancellables = Set<AnyCancellable>()

    private init() {
        let speakerSink = SpeakerSink()
        self.tts = TTSService(sink: speakerSink)

        tts.$isSpeaking
            .receive(on: RunLoop.main)
            .sink { [weak self] speaking in
                self?.isSpeaking = speaking
                if !speaking {
                    self?.isUsingFallback = false
                }
            }
            .store(in: &cancellables)

        tts.onCompletion = { [weak self] in
            Task { @MainActor in self?.isSpeaking = false }
        }
    }

    /// Speaks `text` with `voice` when provided, otherwise falls back to the
    /// system default voice and sets `isUsingFallback`.
    func speak(_ text: String, voice: AVSpeechSynthesisVoice?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let authorized = PersonalVoiceService.shared.authorizationState == .authorized
        isUsingFallback = voice == nil || !authorized
        tts.voiceIdentifier = voice?.identifier

        ensureSessionActive()
        tts.speakDirectly(trimmed)
        isSpeaking = true
    }

    func stop() {
        tts.stop()
        isSpeaking = false
        isUsingFallback = false
    }

    func pause() {
        tts.pause()
    }

    func continueSpeaking() {
        tts.continueSpeaking()
    }

    /// Activates the shared audio session so local playback is audible.
    /// The category is deliberately left as configured elsewhere
    /// (`HearMeOutApp`) — this only makes the existing session active.
    private func ensureSessionActive() {
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(true)
    }
}
