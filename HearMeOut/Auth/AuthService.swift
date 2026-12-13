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

    /// Starts Supabase's authenticated phone-change flow. Supabase sends an
    /// OTP to the new number and keeps it pending until phone_change verifies.
    func sendPhoneChangeOTP(phone: String) async throws {
        try await client.auth.update(user: UserAttributes(phone: phone))
    }

    func verifyPhoneChangeOTP(phone: String, code: String) async throws {
        let response = try await client.auth.verifyOTP(
            phone: phone,
            token: code,
            type: .phoneChange
        )
        if let verifiedSession = response.session {
            session = verifiedSession
        } else {
            session = try await client.auth.session
        }
    }

    func signOut() async throws {
        try await client.auth.signOut()
        session = nil
    }

    func accessToken() async throws -> String {
        // Read through the auth client each time. Its session accessor only
        // refreshes when the stored token is expired or close to expiry; the
        // cached @Published session can otherwise keep returning a stale JWT
        // after a long-running app session and cause backend 401 responses.
        let usableSession = try await client.auth.session
        session = usableSession
        return usableSession.accessToken
    }
}


enum PhoneAuthenticationError: LocalizedError {
    case sessionNotCreated

    var errorDescription: String? {
        "Phone verification did not create a signed-in session. Please try again."
    }
}
