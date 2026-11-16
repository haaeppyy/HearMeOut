import Foundation

/// Whether the server knows this contact's phone number.
///
/// The answer is cached per contact so the app can show "On HearMeOut" or
/// "Not on HearMeOut" without a network round trip on every list render.
enum RegistrationState: String, CaseIterable {
    /// Never checked, or the number was edited since the last check.
    case unknown
    /// The server has a user with this number.
    case registered
    /// The server has no user with this number.
    case notOnApp = "not_on_app"

    var label: String? {
        switch self {
        case .unknown: return nil
        case .registered: return "On HearMeOut"
        case .notOnApp: return "Not on HearMeOut"
        }
    }
}

/// Registration state of a contact: whether they are on HearMeOut.
///
/// - unknown: never looked up (freshly saved contact)
/// - registered: found on the server
/// - not_on_app: server said they are not on the app
/// - blocked: local user has blocked this contact (UI only)
enum RegistrationState: String, CaseIterable {
    case unknown
    case registered
    case not_on_app
    case blocked

    var description: String {
        switch self {
        case .unknown: return "Not checked"
        case .registered: return "On HearMeOut"
        case .not_on_app: return "Not on HearMeOut"
        case .blocked: return "Blocked"
        }
    }
}
