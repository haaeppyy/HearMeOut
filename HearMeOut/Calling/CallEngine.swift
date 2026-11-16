import Foundation
import Supabase
import AudioToolbox

/// Agora engine wrapper with call lifecycle, captions, and speech synthesis.
///
/// This is the heart of HearMeOut — it owns the Agora RTC connection,
/// streams audio from remote playback into speech-to-text, and renders
/// typed text as synthetic speech back into the call.
@MainActor
final class CallEngine: NSObject, AgoraRtcEngineDelegate, ObservableObject {

    // MARK: - Dependencies

    /// The service that knows how to talk to Supabase.
    private let supabase: SupabaseClient

    // MARK: - Engine Properties

    /// Agora engine instance. Public only for testing, otherwise internal.
    let agora: AgoraService

    /// Current call state.
    @Published private(set) var state: CallState = .idle

    /// Transcript store for this call.
    @Published private(set) var transcript: [TranscriptSegment] = []

    // MARK: - Initializer

    init(supabase: SupabaseClient, agora: AgoraService) {
        self.supabase = supabase
        self.agora = agora
        super.init()
        agora.delegate = self
    }

    // MARK: - Public API

    /// Starts an outgoing call to the given contact.
    ///
    /// Throws if the contact has been blocked by the current user, or if the
    /// remote user is not a HearMeOut user.
    func startCall(to contact: Contact) async throws {
        // Check if we have blocked the target user (opposite of G2)
        let isBlocked = try await isBlockedByCurrentUser(targetUserID: contact.remoteUserID ?? contact.id.uuidString)
        if isBlocked {
            print("[CallEngine] Cannot start call: you have blocked this user")
            // Record as blocked/missed? For now, reject
            throw CallError.blockedUser
        }

        // TODO: Also check if the target has blocked us using isBlockedByTarget
        // This will need to call the is_blocked function on the server

        print("[CallEngine] Starting call to \(contact.displayName)")
        // TODO: Implement actual Agora call with text channel setup
    }

    /// Checks if the current user has blocked a target user.
    /// - Parameters:
    ///   - targetUserID: The userID of the person we might have blocked
    /// - Returns: true if we have blocked the target user
    private func isBlockedByCurrentUser(targetUserID: String) async throws -> Bool {
        let currentUserID = try getCurrentUserID()

        let { data, error } = try await supabase
            .from("blocked_users")
            .select("blocked_user_id")
            .eq("user_id", currentUserID)
            .eq("blocked_user_id", targetUserID)
            .single()

        if let error = error {
            print("[CallEngine] Error checking blocked status: \(error)")
            return false
        }

        return data != nil
    }

    /// Gets the current user's ID from the auth system.
    private func getCurrentUserID() async throws -> String {
        let { data, error } = try await supabase.auth.getUser()
        guard let user = data?.user, error == nil else {
            throw CallError.authError("Unable to get current user")
        }
        return user.id
    }

    // MARK: - CallError enum

    enum CallError: Error {
        case blockedUser
        case authError(String)
        case engineError(String)
        case networkError(String)

        var localizedDescription: String {
            switch self {
            case .blockedUser:
                return "You cannot call this user because you have blocked them."
            case .authError(let message):
                return message
            case .engineError(let message):
                return message
            case .networkError(let message):
                return message
            }
        }
    }
}
