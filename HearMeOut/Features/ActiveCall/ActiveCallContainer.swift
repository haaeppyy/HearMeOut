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
            viewModel.setVoiceIdentifier(profileStore.voiceSelectionIdentifier)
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


/// Keeps long call party labels inside a fixed header slot and scrolls them
/// horizontally only when they do not fit.
struct CallPartyTitle: View {
    let title: String
    let fontSize: CGFloat
    @State private var textWidth: CGFloat = 0
    @State private var offset: CGFloat = 0

    private let spacing: CGFloat = 36

    var body: some View {
        GeometryReader { geometry in
            Group {
                if textWidth > geometry.size.width, textWidth > 0 {
                    HStack(spacing: spacing) {
                        label
                        label
                    }
                    .offset(x: offset)
                    .onAppear { startScrolling(in: geometry.size.width) }
                    .onChange(of: title) { _, _ in
                        offset = 0
                        startScrolling(in: geometry.size.width)
                    }
                    .onChange(of: geometry.size.width) { _, width in
                        offset = 0
                        startScrolling(in: width)
                    }
                } else {
                    label
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .center)
            .clipped()
            .onChange(of: textWidth) { _, width in
                if width > geometry.size.width { startScrolling(in: geometry.size.width) }
            }
        }
        .frame(height: fontSize * 1.35)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }

    private var label: some View {
        Text(title)
            .font(.system(size: fontSize, weight: .medium))
            .foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(key: CallPartyTitleWidthKey.self, value: proxy.size.width)
                }
            }
            .onPreferenceChange(CallPartyTitleWidthKey.self) { textWidth = $0 }
    }

    private func startScrolling(in availableWidth: CGFloat) {
        guard textWidth > availableWidth else { return }
        let distance = textWidth + spacing
        withAnimation(.linear(duration: max(5, Double(distance / 28))).repeatForever(autoreverses: false).delay(0.7)) {
            offset = -distance
        }
    }
}

private struct CallPartyTitleWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
