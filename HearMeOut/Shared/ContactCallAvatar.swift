import SwiftUI
import UIKit

/// Contact avatar used in the call history and search results, where the
/// contact may be missing and only a display name is known. Falls back to
/// first-and-last initials rather than the first two letters.
struct ContactCallAvatar: View {
    let contact: Contact?
    let fallbackName: String
    var size: CGFloat = 48

    private var initials: String {
        let name = (contact?.name ?? fallbackName).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.first.map { String($0).uppercased() } ?? "?"
    }

    var body: some View {
        Group {
            if let data = contact?.imageData, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else if contact == nil {
                Image(systemName: "person.fill")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.white)
                    .padding(size * 0.32)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(ProfileAvatar.gradient)
            } else {
                Text(initials)
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(ProfileAvatar.gradient)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}
