import SwiftUI

/// What the app is showing right now.
enum RootState: Equatable {
    /// Checking whether there is a stored session.
    case restoringSession
    /// No session — the user has to sign in.
    case signedOut
    /// Signed in, but the account's profile has not come back yet.
    case loadingProfile
    /// Signed in, but the account has not been through onboarding.
    case needsOnboarding
    /// Signed in and set up.
    case main

    /// Works out what to show from the four things that decide it.
    ///
    /// The order matters: a session that is still being restored hides
    /// everything else, and an account whose profile has not arrived yet
    /// cannot be sent to onboarding or to the app, because the answer is not
    /// known.
    static func resolve(
        isRestoringSession: Bool,
        isSignedIn: Bool,
        isProfileLoaded: Bool,
        needsOnboarding: Bool
    ) -> RootState {
        if isRestoringSession { return .restoringSession }
        if !isSignedIn { return .signedOut }
        if !isProfileLoaded { return .loadingProfile }
        if needsOnboarding { return .needsOnboarding }
        return .main
    }
}

/// The root of the app.
///
/// It owns two things: which screen the user is on, and the presentation of
/// active and incoming calls.
///
/// Both calls are rendered as overlays here rather than as covers from
/// deeper in the hierarchy. The Calls tab already presents a full-screen
/// cover for the call detail screen, and a second cover presented from a
/// different level while that one is up fails to appear at all — so an
/// incoming call that arrives while the user is reading a call detail would
/// silently never ring.
struct RootView: View {
    @EnvironmentObject private var auth: AuthService
    @EnvironmentObject private var stores: AppStores
    @EnvironmentObject private var profileStore: ProfileStore
    @EnvironmentObject private var callCoordinator: AppCallCoordinator
    @State private var isShowingSplash = true
    @State private var isShowingAccountIntro = false
    @State private var isShowingUserQuestions = false
    @State private var resumeFeatureBriefing = false
    @State private var isShowingPhoneSignIn = false
    @State private var isShowingPhoneOTP = false
    @State private var otpIsForNewAccount = false
    @State private var loginOTPCompleted = false
    @State private var pendingSignupName = ""
    @State private var pendingSignupPhone = ""
    @State private var authErrorMessage: String?

    var body: some View {
        ZStack {
            content
                .zIndex(0)

            if isShowingSplash {
                SplashView()
                    .zIndex(100)
            }

            if isShowingAccountIntro {
                ProductIntroOnboarding(startPage: resumeFeatureBriefing ? 3 : 0) {
                    withAnimation(.easeInOut(duration: 0.45)) {
                        isShowingAccountIntro = false
                        isShowingUserQuestions = true
                        resumeFeatureBriefing = false
                    }
                }
                .transition(.opacity)
                .zIndex(100)
            }

            if isShowingUserQuestions {
                PostFeatureQuestionnaireView(
                    onBackToFeatures: {
                        withAnimation(.easeInOut(duration: 0.45)) {
                            isShowingUserQuestions = false
                            resumeFeatureBriefing = true
                            isShowingAccountIntro = true
                        }
                    },
                    onComplete: {
                        withAnimation(.easeInOut(duration: 0.45)) {
                            isShowingUserQuestions = false
                        }
                    }
                )
                .transition(.opacity)
                .zIndex(110)
            }

            if isShowingPhoneSignIn {
                PhoneSignInView(
                    auth: auth,
                    message: $authErrorMessage,
                    onBackToSignIn: { isShowingPhoneSignIn = false },
                    onCodeSent: { name, phone in
                        pendingSignupName = name
                        pendingSignupPhone = phone
                        otpIsForNewAccount = false
                        isShowingPhoneSignIn = false
                        isShowingPhoneOTP = true
                    }
                )
                .transition(.opacity)
                .zIndex(105)
            }

            if isShowingPhoneOTP {
                PhoneOTPVerificationView(
                    auth: auth,
                    phone: pendingSignupPhone,
                    displayName: otpIsForNewAccount ? pendingSignupName : nil,
                    shouldCreateUser: otpIsForNewAccount,
                    onBack: {
                        withAnimation(.easeInOut(duration: 0.35)) {
                            isShowingPhoneOTP = false
                            isShowingPhoneSignIn = !otpIsForNewAccount
                            authErrorMessage = nil
                        }
                    },
                    onVerified: {
                        withAnimation(.easeInOut(duration: 0.45)) {
                            isShowingPhoneOTP = false
                            if otpIsForNewAccount {
                                loginOTPCompleted = false
                                isShowingAccountIntro = true
                            } else {
                                loginOTPCompleted = true
                            }
                            authErrorMessage = nil
                        }
                    },
                    onVerificationFailed: { message in
                        withAnimation(.easeInOut(duration: 0.45)) {
                            isShowingPhoneOTP = false
                            isShowingPhoneSignIn = !otpIsForNewAccount
                            authErrorMessage = message
                        }
                    }
                )
                .transition(.opacity)
                .zIndex(110)
            }

            if let viewModel = callCoordinator.activeCallViewModel {
                ActiveCallContainer(viewModel: viewModel)
                    .zIndex(10)
            }

            if let pending = callCoordinator.pendingIncomingCall {
                IncomingCallOverlay(
                    callerName: pending.callerName,
                    answer: { callCoordinator.answerPendingIncomingCall() },
                    decline: { callCoordinator.declinePendingIncomingCall() }
                )
                .zIndex(20)
            }
        }
        .task {
            // Show the branded splash on every fresh app launch.
            try? await Task.sleep(for: .seconds(2))
            withAnimation(.easeInOut(duration: 0.5)) {
                isShowingSplash = false
            }
        }
        .task(id: auth.userID) {
            guard let userID = auth.userID else { return }
            // Fetching the profile is what decides whether this account
            // still has to go through onboarding.
            await stores.loadProfile(for: userID.uuidString)
            // And the history picks up anything that happened while the app
            // was closed.
            await stores.syncHistory()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .restoringSession:
            ProgressView("Restoring session…")
        case .signedOut:
            PhoneSignUpView(
                auth: auth,
                message: $authErrorMessage,
                onBackToSignIn: {
                    authErrorMessage = nil
                    withAnimation(.easeInOut(duration: 0.45)) { isShowingPhoneSignIn = true }
                },
                onCodeSent: { name, phone in
                    pendingSignupName = name
                    pendingSignupPhone = phone
                    otpIsForNewAccount = true
                    authErrorMessage = nil
                    isShowingPhoneOTP = true
                }
            )
        case .loadingProfile:
            ProgressView("Loading your profile…")
        case .needsOnboarding:
            CommunicationOnboarding(initialName: pendingSignupName, initialPhoneNumber: pendingSignupPhone)
        case .main:
            CallsView(logout: signOut)
        }
    }

    private var state: RootState {
        let resolved = RootState.resolve(
            isRestoringSession: auth.isRestoringSession,
            isSignedIn: auth.session != nil,
            isProfileLoaded: profileStore.isProfileLoaded,
            needsOnboarding: profileStore.needsOnboarding
        )
        if loginOTPCompleted && resolved == .needsOnboarding { return .main }
        return resolved
    }

    private func signOut() {
        loginOTPCompleted = false
        Task {
            try? await auth.signOut()
            callCoordinator.didSignOut()
            stores.resetForSignOut()
        }
    }
}

/// The incoming-call surface, presented as an overlay at the root.
private struct IncomingCallOverlay: View {
    let callerName: String
    let answer: () -> Void
    let decline: () -> Void

    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            IncomingCallView(callerName: callerName, answer: answer, decline: decline)
        }
        .transition(.opacity)
    }
}


/// Branded launch screen shown briefly on each fresh app launch.
struct SplashView: View {
    var body: some View {
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: 0) {
                Image("AppLogo")
                    .resizable()
                    .frame(width: 100, height: 100)
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .padding(.bottom, 24)

                Text("Hear Me Out")
                    .font(.system(size: 40, weight: .semibold, design: .default))
                    .foregroundStyle(.black)

                Text("Communicate your way")
                    .font(.system(size: 24, weight: .regular, design: .default))
                    .foregroundStyle(.black)
                    .padding(.top, 2)
            }
            .padding(.leading, 34)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .frame(height: geometry.size.height)
            .offset(y: geometry.size.height * 0.14)
        }
        .background(Color(red: 227.0 / 255.0, green: 227.0 / 255.0, blue: 227.0 / 255.0))
        .ignoresSafeArea()
        .transition(.opacity)
    }
}


/// Consistent, native layout for the four account creation introduction pages.
private struct ProductIntroOnboarding: View {
    let onComplete: () -> Void
    @State private var page: Int

    init(startPage: Int = 0, onComplete: @escaping () -> Void) {
        self.onComplete = onComplete
        _page = State(initialValue: min(max(startPage, 0), 3))
    }

    private let pages = [
        IntroPage(illustration: "OnboardingTextToSpeech", title: "Text to Speech", description: "Type your response and your voice will reach the other end of the call"),
        IntroPage(illustration: "OnboardingSpeechToText", title: "Speech to Text", description: "Hear what the person on the other end of the call says in live captions"),
        IntroPage(illustration: "OnboardingChooseVoice", title: "Voice of your choice", description: "Choose your voice or create your own to make calling more personal"),
        IntroPage(illustration: "OnboardingAdaptiveInterface", title: "Adaptive Interface", description: "Switch between text and audio mode designed around your communication needs")
    ]

    private let canvas = Color(red: 227.0 / 255.0, green: 227.0 / 255.0, blue: 227.0 / 255.0)
    private let accent = Color(red: 0, green: 136.0 / 255.0, blue: 1)
    private let illustrationFrames: [CGRect] = [
        CGRect(x: 20, y: 102, width: 362, height: 479),
        CGRect(x: 20, y: 115, width: 362, height: 433),
        CGRect(x: 10, y: 185, width: 382, height: 325),
        CGRect(x: 10, y: 200, width: 382, height: 287)
    ]

    var body: some View {
        GeometryReader { geometry in
            let scale = geometry.size.width / 402
            let art = illustrationFrames[page]
            let textInset: CGFloat = (page == 1 || page == 2) ? 21 : 20
            let descriptionTop: CGFloat = page == 1 ? 665 : 663
            let descriptionHeight: CGFloat = 110
            ZStack {
                canvas

                if page < pages.count - 1 {
                    Button(action: onComplete) {
                        Text("Skip")
                            .font(.system(size: 16, weight: .regular))
                            .foregroundStyle(Color(red: 174.0 / 255.0, green: 174.0 / 255.0, blue: 178.0 / 255.0))
                    }
                    .accessibilityLabel("Skip introduction")
                    .position(x: (345 + 16) * scale, y: 84 * scale)
                }

                Image(pages[page].illustration)
                    .resizable()
                    .scaledToFit()
                    .frame(width: art.width * scale, height: art.height * scale)
                    .accessibilityHidden(true)
                    .position(x: (art.midX) * scale, y: art.midY * scale)

                Text(pages[page].title)
                    .font(.system(size: 32 * scale, weight: .semibold))
                    .foregroundStyle(accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: geometry.size.width - (2 * textInset * scale), alignment: .leading)
                    .position(x: geometry.size.width / 2, y: 620 * scale)

                Text(pages[page].description)
                    .font(.system(size: 20 * scale, weight: .regular))
                    .foregroundStyle(.black)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 298 * scale, height: descriptionHeight * scale, alignment: .topLeading)
                    .position(x: (textInset + 149) * scale, y: (descriptionTop + descriptionHeight / 2) * scale)

                Button(action: advance) {
                    Image(systemName: page == pages.count - 1 ? "chevron.right.2" : "chevron.right")
                        .font(.system(size: 24, weight: .regular))
                        .foregroundStyle(.black)
                        .frame(width: 55 * scale, height: 55 * scale)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 15 * scale, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 15 * scale, style: .continuous)
                                .stroke(Color.white.opacity(0.85), lineWidth: 1)
                        }
                        .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
                }
                .accessibilityLabel(page == pages.count - 1 ? "Let’s start" : "Next")
                .position(x: 343.5 * scale, y: 749.5 * scale)

                HStack(spacing: 10 * scale) {
                    ForEach(0..<pages.count, id: \.self) { index in
                        Capsule()
                            .fill(index == page ? accent : Color(red: 209.0 / 255.0, green: 209.0 / 255.0, blue: 214.0 / 255.0))
                    }
                }
                .frame(width: geometry.size.width - (62 * scale), height: 6 * scale)
                .position(x: geometry.size.width / 2, y: 808 * scale)
            }
            .animation(.easeInOut(duration: 0.4), value: page)
        }
        .background(canvas)
        .ignoresSafeArea()
    }

    private func advance() {
        guard page < pages.count - 1 else {
            onComplete()
            return
        }
        withAnimation(.easeInOut(duration: 0.4)) {
            page += 1
        }
    }
}

private struct IntroPage {
    let illustration: String
    let title: String
    let description: String
}
