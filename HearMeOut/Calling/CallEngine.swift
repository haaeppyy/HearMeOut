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

    /// The signaling client for token renewal and blocking checks.
    private let signaling: CallSignalingClient

    // MARK: - Engine Properties

    /// Agora engine instance. Public only for testing, otherwise internal.
    let agora: AgoraService

    /// Current call state.
    @Published private(set) var state: CallState = .idle

    /// Transcript store for this call.
    @Published private(set) var transcript: [TranscriptSegment] = []

    /// Current call ID (if any)
    private var currentCallID: String?

    // MARK: - Initializer

    init(supabase: SupabaseClient, signaling: CallSignalingClient, agora: AgoraService) {
        self.supabase = supabase
        self.signaling = signaling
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
            throw CallError.blockedUser
        }

        // TODO: Also check if the target has blocked us using isBlockedByTarget
        // This will need to call the is_blocked function on the server

        print("[CallEngine] Starting call to \(contact.displayName)")
        // TODO: Implement actual Agora call with text channel setup
    }

    /// Refreshes the Agora token for the current call via the call-join endpoint.
    ///
    /// Called when the Agora engine reports that the current token is about
    /// to expire. Fetches a fresh token and re-joins the channel.
    /// - Parameters:
    ///   - callId: The call ID to refresh the token for
    func refreshToken(for callId: String) async throws {
        do {
            let joinInfo = try await signaling.joinCall(callId: callId)
            // Update the Agora engine with the new token
            await agora.updateToken(joinInfo.rtcToken, rtmToken: joinInfo.rtmToken, channel: joinInfo.agoraChannel, uid: joinInfo.uid)
        } catch {
            print("[CallEngine] Token refresh failed: \(error)")
            throw CallError.tokenRefreshFailed(error)
        }
    }

    /// Checks if the current user has blocked a target user.
    /// - Parameters:
    ///   - targetUserID: The userID of the person we might have blocked
    /// - Returns: true if we have blocked the target user
    private func isBlockedByCurrentUser(targetUserID: String) async throws -> Bool {
        let currentUserID = try getCurrentUserID()

        let response = try await supabase
            .from("blocked_users")
            .select("blocked_user_id")
            .eq("user_id", currentUserID)
            .eq("blocked_user_id", targetUserID)
            .single()

        if let error = response.error {
            print("[CallEngine] Error checking blocked status: \(error)")
            return false
        }

        return response.value != nil
    }

    /// Gets the current user's ID from the auth system.
    private func getCurrentUserID() async throws -> String {
        let response = try await supabase.auth.getUser()
        guard let user = response.user else {
            throw CallError.authError("Unable to get current user")
        }
        return user.id.uuidString
    }

    // MARK: - CallError enum

    enum CallError: Error {
        case blockedUser
        case authError(String)
        case engineError(String)
        case networkError(String)
        case tokenRefreshFailed(Error)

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
            case .tokenRefreshFailed(let error):
                return "Failed to refresh token: \(error.localizedDescription)"
            }
        }
    }
}
