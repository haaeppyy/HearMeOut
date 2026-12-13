import SwiftUI
import UIKit

/// App settings and the sign-out action.
struct ProfileView: View {
    @Binding var profileImage: UIImage?
    let logout: () -> Void
    let dismiss: () -> Void
    @State private var notificationsEnabled = true

    var body: some View {
        ZStack {
            Color(uiColor: .systemGray6)
                .ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    HStack {
                        Button(action: dismiss) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 19, weight: .medium))
                                .foregroundStyle(.black)
                                .frame(width: 46, height: 46)
                                .background(.ultraThinMaterial, in: Circle())
                                .overlay { Circle().stroke(.white.opacity(0.9), lineWidth: 0.8) }
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        Text("Settings")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(.black)

                        Spacer()
                        Color.clear.frame(width: 46, height: 46)
                    }
                    .padding(.horizontal, 28)
                    .padding(.top, 20)

                    VStack(spacing: 25) {
                        SettingsCard {
                            Toggle("Notifications", isOn: $notificationsEnabled)
                                .font(.system(size: 16))
                                .tint(.green)
                                .frame(minHeight: 57)
                        }

                        SettingsSection(title: "Privacy", icon: "lock.shield") {
                            SettingsRow(title: "Privacy and Data", showsDivider: false)
                        }

                        SettingsSection(title: "Support", icon: "questionmark.circle") {
                            SettingsRow(title: "Help Center")
                            SettingsRow(title: "Contact Support")
                            SettingsRow(title: "About", showsDivider: false)
                        }

                        Button(action: logout) {
                            Label("Log Out", systemImage: "rectangle.portrait.and.arrow.right")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.red)
                                .frame(maxWidth: .infinity)
                                .frame(height: 57)
                                .background(Color.red.opacity(0.09), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Signs you out and returns to the sign-in screen.")
                    }
                    .padding(.top, 28)
                    .padding(.horizontal, 36)
                    .padding(.bottom, 36)
                }
            }

        }
    }

}
