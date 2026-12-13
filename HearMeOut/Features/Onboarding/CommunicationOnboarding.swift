import SwiftUI

/// The first-run screen: name, phone number, and how the user prefers to
/// communicate.
///
/// The answers are written to the server, not just to the device, so signing
/// in on a second phone does not ask the same questions again.
struct CommunicationOnboarding: View {
    @EnvironmentObject private var stores: AppStores
    @EnvironmentObject private var profileStore: ProfileStore

    @State private var name = ""
    @State private var phoneNumber = ""
    @State private var selection: CommunicationProfile?
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(initialName: String = "", initialPhoneNumber: String = "") {
        _name = State(initialValue: initialName)
        _phoneNumber = State(initialValue: initialPhoneNumber)
    }

    var body: some View {
        ZStack {
            Color(uiColor: .systemGray6).ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: 30)

                Image("AppLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 60, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                Text("Let’s get to know you")
                    .font(.system(size: 32, weight: .bold))
                    .foregroundStyle(.primary)
                    .padding(.top, 26)

                Text("Tell us how to address you, then choose the experience that feels most natural. You can change this later.")
                    .font(.system(size: 16))
                    .foregroundStyle(.secondary)
                    .padding(.top, 10)
                    .padding(.bottom, 26)

                VStack(spacing: 12) {
                    OnboardingTextField(title: "Name", placeholder: "Your name", text: $name)
                    OnboardingTextField(title: "Phone number", placeholder: "+91 98765 43210", text: $phoneNumber, keyboardType: .phonePad)

                    ForEach(CommunicationProfile.allCases) { profile in
                        CommunicationOptionCard(profile: profile, isSelected: selection == profile) {
                            selection = profile
                        }
                    }
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 14))
                        .foregroundStyle(.red)
                        .padding(.top, 16)
                }

                Color.clear.frame(height: 22)

                Button {
                    Task { await save() }
                } label: {
                    Text(isSaving ? "Saving…" : "Continue")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .background(canContinue ? Color.blue : Color.secondary.opacity(0.35), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!canContinue || isSaving)
                .accessibilityHint(canContinue ? "Saves your profile and communication preference." : "Enter your name and phone number, then select how you communicate to continue.")
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 28)
            }
        }
    }

    private var canContinue: Bool {
        selection != nil
            && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !phoneNumber.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func save() async {
        guard let selection else { return }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)

        // Normalise before it leaves the device, so the number the server
        // stores is the same form it compares against.
        let normalizedPhone: String
        do {
            normalizedPhone = try PhoneNumber.normalize(phoneNumber)
        } catch {
            errorMessage = error.localizedDescription
            return
        }

        do {
            try await stores.saveProfile(
                displayName: trimmedName,
                phone: normalizedPhone,
                communicationProfile: selection.rawValue,
                language: profileStore.language
            )
            profileStore.markOnboardingComplete()
            profileStore.setDefaultCallingInterface(selection.defaultCallingInterface)
        } catch {
            errorMessage = Self.message(for: error)
        }
    }

    private static func message(for error: Error) -> String {
        if let error = error as? CallSignalingClient.SignalingError,
           case .serverError(let status, let message) = error {
            switch status {
            case 409: return message ?? "That phone number is already linked to another account."
            case 400: return message ?? "Please check the details you entered."
            case 429: return "Too many attempts. Please wait a moment and try again."
            default: break
            }
        }
        return error.localizedDescription
    }
}

/// A labelled text field used on the onboarding screen.
private struct OnboardingTextField: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    var keyboardType: UIKeyboardType = .default

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .font(.system(size: 16))
                .keyboardType(keyboardType)
                .textContentType(title == "Name" ? .name : .telephoneNumber)
                .padding(.horizontal, 16)
                .frame(height: 50)
                .background(Color(uiColor: .systemGray5).opacity(0.8), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

/// One selectable communication-profile card.
private struct CommunicationOptionCard: View {
    let profile: CommunicationProfile
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(spacing: 16) {
                Image(systemName: profile.symbol)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(isSelected ? Color.white : Color.blue)
                    .frame(width: 48, height: 48)
                    .background(isSelected ? Color.blue : Color.blue.opacity(0.12), in: Circle())

                VStack(alignment: .leading, spacing: 5) {
                    Text(profile.title)
                        .font(.system(size: 16, weight: .semibold))
                    Text(profile.description)
                        .font(.system(size: 13))
                        .foregroundStyle(isSelected ? Color.primary.opacity(0.72) : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(isSelected ? Color.blue : Color.secondary.opacity(0.45))
            }
            .foregroundStyle(.primary)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? Color.blue.opacity(0.1) : Color(uiColor: .systemGray5).opacity(0.8), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(isSelected ? Color.blue : Color.white.opacity(0.8), lineWidth: isSelected ? 2 : 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(profile.title)
        .accessibilityValue(isSelected ? "Selected" : "Not selected")
        .accessibilityHint(profile.description)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}


/// The two questions shown immediately after the feature briefing.
struct PostFeatureQuestionnaireView: View {
    @EnvironmentObject private var profileStore: ProfileStore
    let onBackToFeatures: () -> Void
    let onComplete: () -> Void

    @State private var page = 0
    @State private var assistanceAnswer: AssistanceAnswer?
    @State private var selectedAssistanceAreas: Set<AssistanceArea> = []
    @State private var assistanceSaveError: String?

    private let canvas = Color(red: 227.0 / 255.0, green: 227.0 / 255.0, blue: 227.0 / 255.0)
    private let blue = Color(red: 0, green: 136.0 / 255.0, blue: 1)
    private let secondaryText = Color(red: 142.0 / 255.0, green: 142.0 / 255.0, blue: 147.0 / 255.0)

    var body: some View {
        GeometryReader { geometry in
            let scale = geometry.size.width / 402
            let canContinue = page == 0 ? assistanceAnswer != nil : !selectedAssistanceAreas.isEmpty
            ZStack {
                canvas

                Capsule()
                    .fill(blue)
                    .frame(width: 172 * scale, height: 5 * scale)
                    .position(x: 108 * scale, y: 72.5 * scale)
                Capsule()
                    .fill(page == 1 ? blue : Color(red: 209.0 / 255.0, green: 209.0 / 255.0, blue: 214.0 / 255.0))
                    .frame(width: 172 * scale, height: 5 * scale)
                    .position(x: 294 * scale, y: 72.5 * scale)

                Button(action: goBack) {
                    HStack(spacing: 0) {
                        Image(systemName: "chevron.backward")
                            .font(.system(size: 12 * scale, weight: .regular))
                            .frame(width: 27 * scale, height: 40 * scale)
                        Text("Prev")
                            .font(.system(size: 13 * scale, weight: .regular))
                            .frame(width: 32 * scale)
                    }
                    .foregroundStyle(secondaryText)
                    .frame(height: 40 * scale)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .position(x: 42 * scale, y: 114 * scale)

                Text("Tell us about yourself")
                    .font(.system(size: 16 * scale, weight: .semibold))
                    .foregroundStyle(.black)
                    .frame(width: 170 * scale)
                    .position(x: 201 * scale, y: 113.5 * scale)

                Text(page == 0 ? "1 of 2" : "2 of 2")
                    .font(.system(size: 12 * scale, weight: .regular))
                    .foregroundStyle(secondaryText)
                    .frame(width: 36 * scale)
                    .position(x: 358 * scale, y: 114 * scale)

                Text(page == 0
                     ? "Would you like\nassistance during calls?"
                     : "Where would you like\nassistance during a call?")
                    .font(.system(size: 32 * scale, weight: .semibold))
                    .foregroundStyle(.black)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 382 * scale, height: 76 * scale)
                    .position(x: 200.5 * scale, y: 286 * scale)

                if page == 0 {
                    answerCard(.yes, y: 407, scale: scale)
                    answerCard(.no, y: 497, scale: scale)
                } else {
                    assistanceCard(.hearing, y: 407, scale: scale)
                    assistanceCard(.speaking, y: 497, scale: scale)
                }

                Button(action: continueForward) {
                    Text(page == 0 ? "Next" : "Continue")
                        .font(.system(size: 16 * scale, weight: .semibold))
                        .foregroundStyle(canContinue ? .white : secondaryText)
                        .frame(width: 343 * scale, height: 51 * scale)
                        .background(
                            canContinue ? blue : Color(red: 209.0 / 255.0, green: 209.0 / 255.0, blue: 214.0 / 255.0),
                            in: RoundedRectangle(cornerRadius: 20 * scale, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .disabled(!canContinue)
                .accessibilityHint(canContinue ? "Continue to the next onboarding step." : "Select an option to continue.")
                .position(x: 200.5 * scale, y: 788.5 * scale)
            }
        }
        .background(canvas)
        .ignoresSafeArea()
        .alert("Unable to save your assistance choice", isPresented: Binding(
            get: { assistanceSaveError != nil },
            set: { if !$0 { assistanceSaveError = nil } }
        )) {
            Button("OK", role: .cancel) { assistanceSaveError = nil }
        } message: {
            Text(assistanceSaveError ?? "")
        }
    }

    private func answerCard(_ answer: AssistanceAnswer, y: CGFloat, scale: CGFloat) -> some View {
        let isSelected = assistanceAnswer == answer
        return Button {
            assistanceAnswer = answer
        } label: {
            Text(answer.title)
                .font(.system(size: 16 * scale, weight: .semibold))
                .foregroundStyle(.black)
                .frame(width: 341 * scale, height: 68 * scale)
                .background(canvas.opacity(0.2), in: RoundedRectangle(cornerRadius: 20 * scale, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 20 * scale, style: .continuous)
                        .stroke(isSelected ? blue : Color.white.opacity(0.72), lineWidth: isSelected ? 2 * scale : 1)
                }
                .shadow(color: .black.opacity(0.25), radius: 4 * scale, y: 4 * scale)
                .contentShape(RoundedRectangle(cornerRadius: 20 * scale, style: .continuous))
        }
        .buttonStyle(.plain)
        .position(x: 200.5 * scale, y: y * scale)
    }

    private func assistanceCard(_ area: AssistanceArea, y: CGFloat, scale: CGFloat) -> some View {
        let isSelected = selectedAssistanceAreas.contains(area)
        let iconWidth: CGFloat = area == .hearing ? 20 : 26
        let labelGap: CGFloat = area == .hearing ? 9 : 6

        return Button {
            if isSelected {
                selectedAssistanceAreas.remove(area)
            } else {
                selectedAssistanceAreas.insert(area)
            }
        } label: {
            HStack(spacing: 0) {
                Image(systemName: area.symbol)
                    .font(.system(size: 22 * scale, weight: .regular))
                    .foregroundStyle(.black)
                    .frame(width: iconWidth * scale, height: 24 * scale)
                Spacer().frame(width: labelGap * scale)
                Text(area.title)
                    .font(.system(size: 16 * scale, weight: .medium))
                    .foregroundStyle(.black)
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 14 * scale, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 30 * scale, height: 30 * scale)
                        .background(blue, in: Circle())
                }
            }
            .padding(.leading, 25 * scale)
            .padding(.trailing, 20 * scale)
            .frame(width: 341 * scale, height: 68 * scale)
            .background(canvas.opacity(0.2), in: RoundedRectangle(cornerRadius: 20 * scale, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20 * scale, style: .continuous)
                    .stroke(isSelected ? blue : Color.white.opacity(0.72), lineWidth: isSelected ? 2 * scale : 1)
            }
            .shadow(color: .black.opacity(0.25), radius: 4 * scale, y: 4 * scale)
            .contentShape(RoundedRectangle(cornerRadius: 20 * scale, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(area.title)
        .accessibilityValue(isSelected ? "Selected" : "Not selected")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .position(x: 200.5 * scale, y: y * scale)
    }

    private func goBack() {
        if page == 1 {
            withAnimation(.easeInOut(duration: 0.35)) { page = 0 }
        } else {
            onBackToFeatures()
        }
    }

    private func continueForward() {
        guard let assistanceAnswer else { return }
        if assistanceAnswer == .no {
            saveAssistanceChoice("none")
        } else if page == 0 {
            withAnimation(.easeInOut(duration: 0.35)) { page = 1 }
        } else if !selectedAssistanceAreas.isEmpty {
            let choice = AssistanceArea.allCases
                .filter { selectedAssistanceAreas.contains($0) }
                .map(\.rawValue)
                .joined(separator: ",")
            saveAssistanceChoice(choice)
        }
    }

    private func saveAssistanceChoice(_ value: String) {
        guard profileStore.setCallAssistance(value) else {
            assistanceSaveError = "Your selection could not be saved. Please try again."
            return
        }
        onComplete()
    }
}

private enum AssistanceAnswer: Equatable {
    case yes
    case no

    var title: String {
        self == .yes ? "Yes" : "No"
    }
}

private enum AssistanceArea: String, CaseIterable, Hashable {
    case hearing
    case speaking

    var title: String {
        switch self {
        case .hearing: "when hearing"
        case .speaking: "when speaking"
        }
    }

    var symbol: String {
        switch self {
        case .hearing: "ear"
        case .speaking: "person.wave.2"
        }
    }
}
