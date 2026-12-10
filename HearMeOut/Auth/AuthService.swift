import Foundation
import Supabase

@MainActor
final class AuthService: ObservableObject {
    static let shared = AuthService()

    @Published private(set) var session: Session?
    @Published private(set) var isRestoringSession = true

    let client: SupabaseClient

    private init() {
        client = SupabaseClient(
            supabaseURL: URL(string: Secrets.supabaseURL)!,
            supabaseKey: Secrets.supabaseAnonKey
        )

        Task { await restoreSession() }
    }

    var userID: UUID? { session?.user.id }

    func restoreSession() async {
        defer { isRestoringSession = false }
        do {
            session = try await client.auth.session
        } catch {
            session = nil
        }
    }

    func signIn(email: String, password: String) async throws {
        session = try await client.auth.signIn(email: email, password: password)
    }

    /// If email confirmation is enabled in Supabase, this creates the user
    /// but leaves `session` nil until they verify their email and sign in.
    func signUp(email: String, password: String) async throws -> Bool {
        let result = try await client.auth.signUp(email: email, password: password)
        session = result.session
        return result.session != nil
    }

    /// Sends a phone OTP for account creation or phone sign-in.
    func sendPhoneOTP(
        phone: String,
        displayName: String? = nil,
        shouldCreateUser: Bool
    ) async throws {
        let metadata: [String: AnyJSON]? = displayName.map { ["display_name": .string($0)] }
        try await client.auth.signInWithOTP(
            phone: phone,
            shouldCreateUser: shouldCreateUser,
            data: metadata
        )
    }

    /// Verifies an SMS code and adopts the resulting Supabase session.
    func verifyPhoneOTP(phone: String, code: String) async throws {
        let response = try await client.auth.verifyOTP(phone: phone, token: code, type: .sms)
        guard let verifiedSession = response.session else {
            throw PhoneAuthenticationError.sessionNotCreated
        }
        session = verifiedSession
    }

    func signOut() async throws {
        try await client.auth.signOut()
        session = nil
    }

    func accessToken() async throws -> String {
        // Supabase persists and refreshes the authenticated session as needed.
        // Do not force a refresh for every signaling request: during a call
        // that creates needless network traffic and can race concurrent joins.
        if let session { return session.accessToken }
        let restoredSession = try await client.auth.session
        session = restoredSession
        return restoredSession.accessToken
    }
}


enum PhoneAuthenticationError: LocalizedError {
    case sessionNotCreated

    var errorDescription: String? {
        "Phone verification did not create a signed-in session. Please try again."
    }
}
