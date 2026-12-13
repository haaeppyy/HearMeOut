import SwiftUI

/// The active call screen.
///
/// It shows one of two skins over the same view model — the audio skin and
/// the text skin — and the user can swap between them while the call is
/// running without interrupting it. Which skin opens first is the user's
/// default calling interface.
///
/// The container owns the view model for the length of the call; the skins
/// only observe it.
struct ActiveCallContainer: View {
    @StateObject private var viewModel: CallViewModel
    @EnvironmentObject private var profileStore: ProfileStore
    @EnvironmentObject private var contactsStore: ContactsStore

    /// Which skin is showing. `nil` until the default has been applied.
    @State private var skin: Skin?

    private enum Skin {
        case audio
        case text
    }

    init(viewModel: CallViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        ZStack {
            switch skin {
            case .audio:
                AudioCallView(
                    viewModel: viewModel,
                    contact: contact,
                    showTextMode: profileStore.needsCallAssistance ? { skin = .text } : nil,
                    endCall: { viewModel.endCall() }
                )
            case .text:
                TextCallView(
                    viewModel: viewModel,
                    contact: contact,
                    showAudioMode: { skin = .audio },
                    endCall: { viewModel.endCall() }
                )
            case nil:
                Color.black.ignoresSafeArea()
            }

            if viewModel.needsTranscriptSaveDecision {
                postCallSavePrompt
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    .zIndex(3)
            }
        }
        .onAppear {
            guard skin == nil else { return }
            let startsInTextMode = profileStore.needsCallAssistance
                && profileStore.defaultCallingInterface == "Text Mode"
            skin = startsInTextMode ? .text : .audio
            viewModel.setInitialInterface(isTextMode: startsInTextMode)
            viewModel.setRemoteAudioAudible(!startsInTextMode)
            // Captions and speech synthesis follow the user's language.
            viewModel.setLanguage(profileStore.language)
        }
        .onChange(of: skin) { _, newSkin in
            viewModel.setInterfaceMode(isTextMode: newSkin == .text)
            viewModel.setRemoteAudioAudible(newSkin != .text)
        }
        .preferredColorScheme(.dark)
    }

    private var postCallSavePrompt: some View {
        ZStack {
            Color.black.opacity(0.28).ignoresSafeArea()
            VStack(spacing: 18) {
                Text("Do you want to save the\nconversation?")
                    .font(.system(size: 16, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.black)
                HStack(spacing: 7) {
                    Button("No") { viewModel.resolveTranscriptSaveDecision(save: false) }
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Color.black.opacity(0.11), in: Capsule())
                    Button("Yes") { viewModel.resolveTranscriptSaveDecision(save: true) }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Color.blue, in: Capsule())
                }
                .font(.system(size: 16, weight: .medium))
            }
            .padding(18)
            .frame(width: 300)
            .background(Color.white.opacity(0.82), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .shadow(color: .black.opacity(0.22), radius: 28, y: 14)
        }
    }

    /// The saved contact for the other party, when the app knows them.
    private var contact: Contact? {
        guard let phone = viewModel.otherPartyPhone else { return nil }
        return contactsStore.contact(matching: phone)
    }
}
