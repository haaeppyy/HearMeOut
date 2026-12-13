import AVFoundation
import Foundation

/// Authorization state for using the user's Personal Voice.
///
/// The app never receives raw audio or the voice model — it only speaks
/// through `AVSpeechSynthesizer` using an authorized personal voice.
enum AuthorizationState: Equatable {
    case notDetermined
    case authorized
    case denied
    case unsupported
}

/// Manages Personal Voice authorization and the list of available personal
/// voices. `@MainActor`, MVVM style.
///
/// Authorization is never requested on launch — only when the user tries to
/// use the feature.
@MainActor
final class PersonalVoiceService: ObservableObject {
    static let shared = PersonalVoiceService()

    /// Current authorization state.
    @Published private(set) var authorizationState: AuthorizationState = .notDetermined

    /// Personal voices currently available to the app (empty until authorized).
    @Published private(set) var personalVoices: [AVSpeechSynthesisVoice] = []

    private init() {
        refreshAuthorizationState()
    }

    /// Maps the system authorization status to the app's own enum.
    private func map(_ status: AVSpeechSynthesizer.PersonalVoiceAuthorizationStatus) -> AuthorizationState {
        switch status {
        case .authorized: return .authorized
        case .denied: return .denied
        case .notDetermined: return .notDetermined
        case .unsupported: return .unsupported
        @unknown default: return .unsupported
        }
    }

    private func refreshAuthorizationState() {
        authorizationState = map(AVSpeechSynthesizer.personalVoiceAuthorizationStatus)
    }

    /// Requests authorization from the user.
    ///
    /// Only call this when the user tries to use the feature — never on
    /// launch. On approval, refreshes the voices list.
    func requestAuthorization() async -> AuthorizationState {
        let status = await AVSpeechSynthesizer.requestPersonalVoiceAuthorization()
        authorizationState = map(status)
        if status == .authorized {
            refresh()
        }
        return authorizationState
    }

    /// All personal voices currently installed and authorized.
    func availablePersonalVoices() -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter { $0.voiceTraits.contains(.isPersonalVoice) }
    }

    /// Refreshes the voices list (e.g. after the user returns from Settings
    /// having created a new voice).
    func refresh() {
        personalVoices = availablePersonalVoices()
    }
}
