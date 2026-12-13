import SwiftUI
import UIKit
import PhotosUI

/// The signed-in user's contact card and its editable state.
struct MyProfileContactDetailView: View {
    @Binding var image: UIImage?
    let close: () -> Void

    @EnvironmentObject private var profileStore: ProfileStore
    @EnvironmentObject private var stores: AppStores
    @EnvironmentObject private var auth: AuthService
    @Environment(\.dismiss) private var dismiss

    @State private var isEditing = false
    @State private var draftName = ""
    @State private var draftPhone = ""
    @State private var draftAssistance: Set<String> = []
    @State private var draftVoice = "Female - English"
    @State private var isVoicePickerExpanded = false
    @State private var draftImage: UIImage?
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var isShowingPhoneChange = false
    @State private var errorMessage: String?

    private let background = Color(red: 243 / 255, green: 243 / 255, blue: 243 / 255)
    private let voiceChoices = ["Female - English", "Male - English"]

    private var currentAssistance: Set<String> {
        Set((profileStore.callAssistance ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { ["hearing", "speaking"].contains($0) })
    }

    private var currentName: String {
        let name = profileStore.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "My profile" : name
    }

    var body: some View {
        ZStack {
            background.ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    navigationBar
                    avatar
                    nameView
                        .padding(.top, 9)
                        .frame(height: 29)

                    profileDetails
                        .padding(.top, isEditing ? 31 : 26)
                        .padding(.horizontal, 36)
                        .padding(.bottom, 32)
                }
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .onAppear(perform: resetDraft)
        .onChange(of: selectedPhoto) { _, newPhoto in
            Task {
                guard let newPhoto,
                      let data = try? await newPhoto.loadTransferable(type: Data.self),
                      let selectedImage = UIImage(data: data) else { return }
                await MainActor.run { draftImage = selectedImage }
            }
        }
        .fullScreenCover(isPresented: $isShowingPhoneChange) {
            PhoneNumberChangeFlow(
                auth: auth,
                currentPhone: draftPhone,
                onVerified: { verifiedPhone in
                    await acceptVerifiedPhone(verifiedPhone)
                }
            )
        }
        .alert("Profile update", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "Please try again.")
        }
    }

    private var navigationBar: some View {
        HStack {
            profileActionButton(symbol: "chevron.left", size: 50, action: {
                if isEditing {
                    isEditing = false
                    resetDraft()
                } else {
                    close()
                }
            })

            Spacer()

            if isEditing {
                profileActionButton(symbol: "checkmark", size: 50, action: saveDraft)
            } else {
                Button("Edit") {
                    resetDraft()
                    isEditing = true
                }
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(.black)
                .frame(width: 72, height: 50)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay { Capsule().stroke(.white.opacity(0.9), lineWidth: 0.8) }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 21)
        .padding(.top, 22)
        .frame(height: 72, alignment: .top)
    }

    private var avatar: some View {
        ZStack(alignment: .bottomTrailing) {
            ProfileAvatar(size: 128, image: isEditing ? draftImage : image)
                .frame(width: 150, height: 153)

            if isEditing {
                PhotosPicker(selection: $selectedPhoto, matching: .images) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 37, height: 38)
                        .background(Color(uiColor: .systemGray), in: Circle())
                        .overlay { Circle().stroke(background, lineWidth: 2) }
                }
                .buttonStyle(.plain)
                .offset(x: -12, y: -11)
            }
        }
        .padding(.top, -1)
    }

    @ViewBuilder
    private var nameView: some View {
        if isEditing {
            TextField("Name", text: $draftName)
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(.black)
                .multilineTextAlignment(.center)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .frame(maxWidth: .infinity)
                .frame(height: 29)
        } else {
            Text(currentName)
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(.black)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .frame(height: 29)
        }
    }

    private var profileDetails: some View {
        VStack(alignment: .leading, spacing: 0) {
            detailLabel("Phone")
                .padding(.bottom, 8)

            HStack(spacing: 8) {
                Text(draftPhone.isEmpty ? "Not provided" : draftPhone)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Color(red: 45 / 255, green: 45 / 255, blue: 45 / 255))
                    .lineLimit(1)
                Spacer()
                if isEditing {
                    Button { isShowingPhoneChange = true } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color(uiColor: .systemGray))
                            .frame(width: 24, height: 24)
                            .background(Color(uiColor: .systemGray5), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Change phone number, verify with OTP")
                }
            }
            .frame(height: 24)
            .padding(.bottom, 4)

            separator

            detailLabel("Assistance during calling")
                .padding(.top, 4)
                .padding(.bottom, 10)

            assistanceRow(title: "when Hearing", key: "hearing")
            assistanceRow(title: "when Speaking", key: "speaking")
                .padding(.bottom, -2)

            separator

            if isEditing {
                if !draftAssistance.isEmpty {
                    detailLabel("Voice")
                        .padding(.top, 4)
                        .padding(.bottom, 8)
                    voicePicker
                }
            } else if profileStore.needsCallAssistance {
                detailLabel("Voice")
                    .padding(.top, 4)
                    .padding(.bottom, 8)
                Text(profileStore.voiceSelection)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Color(red: 45 / 255, green: 45 / 255, blue: 45 / 255))
                    .frame(height: 24, alignment: .leading)
                    .padding(.leading, 1)
            }
        }
    }

    private var voicePicker: some View {
        VStack(spacing: 0) {
            Button { isVoicePickerExpanded.toggle() } label: {
                HStack {
                    Text(draftVoice)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Color(red: 45 / 255, green: 45 / 255, blue: 45 / 255))
                    Spacer()
                    Image(systemName: isVoicePickerExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 18)
                .frame(height: 45)
                .background(Color(red: 217 / 255, green: 217 / 255, blue: 217 / 255))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isVoicePickerExpanded {
                VStack(spacing: 0) {
                    ForEach(voiceChoices, id: \.self) { voice in
                        Button {
                            draftVoice = voice
                            isVoicePickerExpanded = false
                        } label: {
                            HStack {
                                Text(voice).font(.system(size: 16, weight: .regular))
                                Spacer()
                            }
                            .foregroundStyle(draftVoice == voice ? Color(red: 45 / 255, green: 45 / 255, blue: 45 / 255) : .primary)
                            .padding(.horizontal, 9)
                            .frame(height: 35)
                            .background {
                                if draftVoice == voice {
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .stroke(Color.blue, lineWidth: 1)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 12)
                        .frame(height: 41)
                    }

                    Button {
                        // Custom voice setup is intentionally left unconnected.
                    } label: {
                        HStack {
                            Text("Custom Voice")
                                .font(.system(size: 16, weight: .regular))
                                .foregroundStyle(Color.blue)
                            Spacer()
                        }
                        .padding(.horizontal, 21)
                        .frame(height: 41)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 5)
                .background(Color(red: 232 / 255, green: 232 / 255, blue: 232 / 255))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func assistanceRow(title: String, key: String) -> some View {
        let isSelected = isEditing ? draftAssistance.contains(key) : currentAssistance.contains(key)
        let indicatorSize: CGFloat = isEditing ? 32 : 22
        return HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Color(red: 45 / 255, green: 45 / 255, blue: 45 / 255))
            Spacer()
            ZStack {
                if isEditing {
                    Circle()
                        .stroke(isSelected ? Color.blue : Color(uiColor: .systemGray4), lineWidth: 1)
                        .frame(width: indicatorSize, height: indicatorSize)
                }
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: isEditing ? 12 : 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(Color.blue, in: Circle())
                } else if isEditing {
                    Circle()
                        .fill(Color(uiColor: .systemGray5))
                        .frame(width: 22, height: 22)
                } else {
                    Image(systemName: "minus")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.gray)
                        .frame(width: 22, height: 22)
                        .background(Color(uiColor: .systemGray5), in: Circle())
                        .overlay { Circle().stroke(Color(uiColor: .systemGray4), lineWidth: 0.8) }
                }
            }
            .frame(width: indicatorSize, height: indicatorSize)
        }
        .padding(.horizontal, 1)
        .frame(height: 44)
        .contentShape(Rectangle())
        .if(isEditing) { view in
            view.onTapGesture {
                if isSelected {
                    draftAssistance.remove(key)
                    if draftAssistance.isEmpty { isVoicePickerExpanded = false }
                } else {
                    draftAssistance.insert(key)
                }
            }
        }
    }

    private func detailLabel(_ value: String) -> some View {
        Text(value)
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(Color(red: 114 / 255, green: 114 / 255, blue: 114 / 255))
            .frame(height: 19, alignment: .leading)
    }

    private var separator: some View {
        Rectangle()
            .fill(Color.black.opacity(0.1))
            .frame(height: 1)
            .frame(maxWidth: .infinity)
            .frame(height: 21)
    }

    private func profileActionButton(symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: symbol == "checkmark" ? 24 : 22, weight: .medium))
                .foregroundStyle(.black)
                .frame(width: size, height: size)
                .background(.ultraThinMaterial, in: Circle())
                .overlay { Circle().stroke(.white.opacity(0.9), lineWidth: 0.8) }
        }
        .buttonStyle(.plain)
    }

    private func resetDraft() {
        draftName = profileStore.displayName
        draftPhone = profileStore.phoneNumber
        draftAssistance = currentAssistance
        draftVoice = profileStore.voiceSelection
        draftImage = image
    }

    private func saveDraft() {
        Task {
            do {
                let syncError = try await saveProfile(name: draftName, phone: draftPhone)
                isEditing = false
                if let syncError {
                    errorMessage = "Saved on this device, but couldn't sync to your account: \(syncError)"
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func acceptVerifiedPhone(_ phone: String) async {
        draftPhone = phone
        do {
            if let syncError = try await saveProfile(name: profileStore.displayName, phone: phone) {
                errorMessage = "Your verified number is saved on this device, but couldn't sync to your account: \(syncError)"
            }
        } catch {
            // The Supabase phone change has already been verified. Keep it in
            // the local profile so the user can retry saving the backend row.
            try? profileStore.update { $0.phoneNumber = phone }
            errorMessage = error.localizedDescription
        }
    }

    private func saveProfile(name: String, phone: String) async throws -> String? {
        let cleanedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedName.isEmpty else {
            throw ProfileEditError.nameRequired
        }
        let normalizedPhone = try PhoneNumber.normalize(phone)
        let assistance = draftAssistance.isEmpty
            ? "none"
            : ["hearing", "speaking"].filter { draftAssistance.contains($0) }.joined(separator: ",")
        try profileStore.update { record in
            record.name = cleanedName
            record.phoneNumber = normalizedPhone
            record.callAssistance = assistance
            if draftAssistance.isEmpty {
                record.defaultCallingInterface = "Audio Mode"
            }
            record.voiceSelection = draftVoice
            record.profileImageData = draftImage?.jpegData(compressionQuality: 0.9)
            record.profileSyncPending = true
        }
        image = draftImage
        do {
            try await stores.updateProfile(displayName: cleanedName, phone: normalizedPhone)
            return nil
        } catch {
            // Keep all profile fields saved locally even when the signaling
            // service rejects the sync request (for example, HTTP 401).
            return error.localizedDescription
        }
    }
}

private enum ProfileEditError: LocalizedError {
    case nameRequired

    var errorDescription: String? {
        "Enter your name before saving."
    }
}

/// Phone changes use Supabase's phone_change OTP type and only become
/// part of the profile after the new number has been verified.
private struct PhoneNumberChangeFlow: View {
    @ObservedObject var auth: AuthService
    let currentPhone: String
    let onVerified: (String) async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var enteredPhone = ""
    @State private var pendingPhone: String?
    @State private var isSending = false
    @State private var isSaving = false
    @State private var errorMessage: String?

    private let background = Color(red: 227 / 255, green: 227 / 255, blue: 227 / 255)
    private let blue = Color(red: 0, green: 136 / 255, blue: 1)

    var body: some View {
        ZStack {
            background.ignoresSafeArea()

            if let pendingPhone {
                PhoneOTPVerificationView(
                    auth: auth,
                    phone: pendingPhone,
                    displayName: nil,
                    shouldCreateUser: false,
                    isPhoneChange: true,
                    onVerified: {
                        Task {
                            isSaving = true
                            await onVerified(pendingPhone)
                            isSaving = false
                            dismiss()
                        }
                    },
                    onVerificationFailed: { errorMessage = $0 }
                )
                .overlay(alignment: .topLeading) {
                    Button { self.pendingPhone = nil } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(.black)
                            .frame(width: 46, height: 46)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay { Circle().stroke(.white.opacity(0.9), lineWidth: 0.8) }
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 24)
                    .padding(.top, 12)
                }
            } else {
                phoneEntry
            }

            if isSaving {
                ProgressView("Saving phone number…")
                    .padding(20)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .alert("Phone verification", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "Please try again.")
        }
    }

    private var phoneEntry: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Button("Cancel") { dismiss() }
                    .foregroundStyle(.blue)
                Spacer()
                Text("Change Phone Number")
                    .font(.system(size: 17, weight: .semibold))
                Spacer()
                Color.clear.frame(width: 46)
            }
            .padding(.top, 20)

            Text("Enter the new number. We’ll send a verification code before changing your account.")
                .font(.system(size: 16))
                .foregroundStyle(.secondary)

            TextField("Phone number", text: $enteredPhone)
                .keyboardType(.phonePad)
                .font(.system(size: 18))
                .padding(.horizontal, 16)
                .frame(height: 54)
                .background(Color(uiColor: .systemGray5), in: RoundedRectangle(cornerRadius: 14))

            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 14))
                    .foregroundStyle(.red)
            }

            Button(action: sendOTP) {
                Text(isSending ? "Sending…" : "Send verification code")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 51)
                    .background(blue, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .disabled(isSending || enteredPhone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            Spacer()
        }
        .padding(.horizontal, 28)
        .background(background)
    }

    private func sendOTP() {
        errorMessage = nil
        isSending = true
        Task {
            defer { isSending = false }
            do {
                let phone = try PhoneNumber.normalize(enteredPhone)
                guard PhoneNumber.matchingKey(phone) != PhoneNumber.matchingKey(currentPhone) else {
                    errorMessage = "That is already your current phone number."
                    return
                }
                try await auth.sendPhoneChangeOTP(phone: phone)
                pendingPhone = phone
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private extension View {
    @ViewBuilder
    func `if`<Content: View>(_ condition: Bool, transform: (Self) -> Content) -> some View {
        if condition { transform(self) } else { self }
    }
}
