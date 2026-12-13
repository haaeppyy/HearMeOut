import SwiftUI
import UIKit

/// Presents iOS's activity chooser immediately when an invite is requested.
/// The selected app receives the invitation text and the dialed number.
struct InviteSheet: UIViewControllerRepresentable {
    let displayName: String
    let phoneNumber: String

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [inviteText], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}

    private var inviteText: String {
        let recipient = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let greeting = recipient.isEmpty || recipient == phoneNumber ? "Join me" : "Join me, \(recipient)"
        return "\(greeting) on HearMeOut so we can call each other at \(phoneNumber): https://hearmeout.app/invite"
    }
}
