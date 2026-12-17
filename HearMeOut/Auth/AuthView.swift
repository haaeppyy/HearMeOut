import SwiftUI

struct AuthView: View {
    @ObservedObject var auth: AuthService
    let onCreateAccount: () -> Void
    let onSignInWithPhone: () -> Void
    let message: String?

    @State private var email = ""
    @State private var password = ""
    @State private var isWorking = false
    @State private var signInError: String?

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "waveform.circle")
                .font(.system(size: 64))
                .foregroundStyle(Color.accentColor)
            Text("HearMeOut")
                .font(.largeTitle.bold())
            Text("Sign in to make and receive calls.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            TextField("Email", text: $email)
                .textInputAutocapitalization(.never)
                .keyboardType(.emailAddress)
                .textContentType(.emailAddress)
                .autocorrectionDisabled()
                .textFieldStyle(.roundedBorder)
            SecureField("Password", text: $password)
                .textContentType(.password)
                .textFieldStyle(.roundedBorder)

            if let visibleMessage = signInError ?? message {
                Text(visibleMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Button(isWorking ? "Signing in…" : "Sign in", action: signIn)
                .buttonStyle(.borderedProminent)
                .disabled(isWorking || email.isEmpty || password.isEmpty)
            Button("Sign in with phone", action: onSignInWithPhone)
                .buttonStyle(.plain)
                .foregroundStyle(Color.blue)
            Button("Create account", action: onCreateAccount)
                .buttonStyle(.plain)
            Spacer()
        }
        .padding(32)
    }

    private func signIn() {
        isWorking = true
        signInError = nil
        Task {
            do {
                try await auth.signIn(email: email, password: password)
            } catch {
                signInError = error.localizedDescription
            }
            isWorking = false
        }
    }
}

private enum SignupInputField: Hashable {
    case name
    case phone
}

private struct SignupFieldFramePreferenceKey: PreferenceKey {
    static var defaultValue: [SignupInputField: CGRect] = [:]

    static func reduce(value: inout [SignupInputField: CGRect], nextValue: () -> [SignupInputField: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}

private struct OTPCodeFramePreferenceKey: PreferenceKey {
    static var defaultValue = CGRect.zero

    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}

/// The redesigned phone-first account creation screen.
struct PhoneSignUpView: View {
    @ObservedObject var auth: AuthService
    @Binding var message: String?
    let onBackToSignIn: () -> Void
    let onCodeSent: (_ name: String, _ phone: String) -> Void

    @State private var name = ""
    @State private var phone = ""
    @State private var acceptedTerms = false
    @State private var isSendingCode = false
    @State private var errorMessage: String?
    @FocusState private var focusedInput: SignupInputField?
    @State private var inputFrames: [SignupInputField: CGRect] = [:]
    @State private var isKeyboardVisible = false

    private let blue = Color(red: 0, green: 136.0 / 255.0, blue: 1)
    private let background = Color(red: 227.0 / 255.0, green: 227.0 / 255.0, blue: 227.0 / 255.0)
    private let disabledButton = Color(red: 209.0 / 255.0, green: 209.0 / 255.0, blue: 214.0 / 255.0)
    private let disabledButtonText = Color(red: 174.0 / 255.0, green: 174.0 / 255.0, blue: 178.0 / 255.0)

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    Text("Sign Up")
                        .font(.system(size: 32, weight: .semibold))
                        .foregroundStyle(.black)
                    Text("Enter your details to create an account")
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(Color(uiColor: .systemGray))
                        .padding(.top, 16)

                    VStack(spacing: 20) {
                        SignupTextField(symbol: "person.fill", placeholder: "Name", text: $name, keyboard: .default, focusBinding: $focusedInput, focusValue: .name)
                        SignupTextField(symbol: "phone.fill", placeholder: "Phone no", text: $phone, keyboard: .phonePad, focusBinding: $focusedInput, focusValue: .phone)
                    }
                    .padding(.top, 28)
                    .frame(maxWidth: 343)

                    if let visibleError = errorMessage ?? message {
                        Text(visibleError)
                            .font(.system(size: 14))
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 343)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 14)
                    }

                    HStack(alignment: .top, spacing: 16) {
                        Button { acceptedTerms.toggle() } label: {
                            ZStack {
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(acceptedTerms ? blue : Color(red: 0.85, green: 0.85, blue: 0.85))
                                RoundedRectangle(cornerRadius: 4)
                                    .stroke(Color.gray.opacity(0.35), lineWidth: 1)
                                if acceptedTerms {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(.white)
                                }
                            }
                            .frame(width: 24, height: 24)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(acceptedTerms ? "Terms accepted" : "Accept terms and privacy policy")

                        (Text("By Creating an Account, I accept the ") +
                         Text("terms of Use").underline() +
                         Text(" and ") +
                         Text("Privacy Policy").underline())
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(Color(uiColor: .systemGray))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.top, 36)
                    .frame(maxWidth: 343)

                    Button(action: sendCode) {
                        Text(isSendingCode ? "Sending code…" : "Create Account")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(canCreateAccount ? .white : disabledButtonText)
                            .frame(maxWidth: .infinity)
                            .frame(height: 51)
                            .background(canCreateAccount ? blue : disabledButton, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canCreateAccount || isSendingCode)
                    .padding(.top, 28)
                    .frame(maxWidth: 343)

                    HStack(spacing: 4) {
                        Text("Already have an account,")
                            .foregroundStyle(.black)
                        Button("Log In", action: onBackToSignIn)
                            .foregroundStyle(blue)
                    }
                    .font(.system(size: 16, weight: .regular))
                    .padding(.top, 20)
                }
                .frame(maxWidth: 343)
                .padding(.horizontal, 32)
                .padding(.top, isKeyboardVisible ? 37 : geometry.size.height * 0.20)
                .padding(.bottom, 48)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .top)
            }
            .scrollDismissesKeyboard(.interactively)
            .coordinateSpace(name: "signupScreen")
            .onPreferenceChange(SignupFieldFramePreferenceKey.self) { inputFrames = $0 }
            .simultaneousGesture(
                SpatialTapGesture(coordinateSpace: .named("signupScreen"))
                    .onEnded { tap in
                        guard focusedInput != nil else { return }
                        let tappedInput = inputFrames.values.contains { $0.contains(tap.location) }
                        if !tappedInput {
                            focusedInput = nil
                        }
                    }
            )
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                isKeyboardVisible = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                isKeyboardVisible = false
            }
            .animation(.easeInOut(duration: 0.25), value: isKeyboardVisible)
            .background(background)
        }
        .background(background.ignoresSafeArea())
    }

    private var canCreateAccount: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !phone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && acceptedTerms
    }

    private func sendCode() {
        guard canCreateAccount else { return }
        isSendingCode = true
        errorMessage = nil
        message = nil
        Task {
            defer { isSendingCode = false }
            do {
                let normalizedPhone = try PhoneNumber.normalize(phone)
                let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                try await auth.sendPhoneOTP(phone: normalizedPhone, displayName: trimmedName, shouldCreateUser: true)
                onCodeSent(trimmedName, normalizedPhone)
            } catch {
                let description = error.localizedDescription.lowercased()
                if description.contains("already registered") || description.contains("user already exists") {
                    errorMessage = "This number already exists as a registered account. Please log in."
                } else {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}

/// Phone sign-in follows the Log In frames in the HearMeOut Figma file.
struct PhoneSignInView: View {
    @ObservedObject var auth: AuthService
    @Binding var message: String?
    let onBackToSignIn: () -> Void
    let onCodeSent: (_ name: String, _ phone: String) -> Void

    @State private var name = ""
    @State private var phone = ""
    @State private var isSendingCode = false
    @State private var errorMessage: String?
    @State private var isKeyboardVisible = false
    @FocusState private var focusedInput: SignupInputField?

    private let blue = Color(red: 0, green: 136.0 / 255.0, blue: 1)
    private let background = Color(red: 227.0 / 255.0, green: 227.0 / 255.0, blue: 227.0 / 255.0)
    private let disabledButton = Color(red: 209.0 / 255.0, green: 209.0 / 255.0, blue: 214.0 / 255.0)
    private let disabledButtonText = Color(red: 174.0 / 255.0, green: 174.0 / 255.0, blue: 178.0 / 255.0)

    var body: some View {
        GeometryReader { _ in
            VStack(spacing: 0) {
                Text("Log In")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(.black)
                    .frame(height: 38)

                Text("Enter your details to log in to your account")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(Color(red: 142.0 / 255.0, green: 142.0 / 255.0, blue: 147.0 / 255.0))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 16)

                VStack(spacing: 20) {
                    LoginTextField(
                        symbol: "person.fill",
                        placeholder: "Name",
                        text: $name,
                        keyboard: .default,
                        focusBinding: $focusedInput,
                        focusValue: .name
                    )
                    LoginTextField(
                        symbol: "phone.fill",
                        placeholder: "Phone no",
                        text: $phone,
                        keyboard: .phonePad,
                        focusBinding: $focusedInput,
                        focusValue: .phone
                    )
                }
                .padding(.top, isKeyboardVisible ? 37 : 30)

                if let visibleError = errorMessage ?? message {
                    Text(visibleError)
                        .font(.system(size: 14))
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .padding(.top, 12)
                }

                Button(action: sendCode) {
                    Text(isSendingCode ? "Sending code…" : "Continue")
                        .font(.system(size: 16, weight: canContinue ? .semibold : .regular))
                        .foregroundStyle(canContinue ? .white : disabledButtonText)
                        .frame(maxWidth: .infinity)
                        .frame(height: 51)
                        .background(canContinue ? blue : disabledButton, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!canContinue || isSendingCode)
                .padding(.top, isKeyboardVisible ? 29 : 32)

                HStack(spacing: 4) {
                    Text("Don’t have an account,")
                        .foregroundStyle(.black)
                    Button("Sign Up", action: onBackToSignIn)
                        .foregroundStyle(blue)
                }
                .font(.system(size: 16, weight: .regular))
                .padding(.top, 20)
            }
            .padding(.horizontal, 29)
            .padding(.top, isKeyboardVisible ? 87 : 149)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(background)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                isKeyboardVisible = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                isKeyboardVisible = false
            }
            .animation(.easeInOut(duration: 0.25), value: isKeyboardVisible)
        }
        .background(background.ignoresSafeArea())
    }

    private var canContinue: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !phone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func sendCode() {
        guard canContinue else { return }
        isSendingCode = true
        errorMessage = nil
        message = nil
        Task {
            defer { isSendingCode = false }
            do {
                let normalizedPhone = try PhoneNumber.normalize(phone)
                let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                try await auth.sendPhoneOTP(phone: normalizedPhone, shouldCreateUser: false)
                focusedInput = nil
                onCodeSent(trimmedName, normalizedPhone)
            } catch {
                let description = error.localizedDescription.lowercased()
                if description.contains("user not found") || description.contains("not registered") || description.contains("signups not allowed") {
                    errorMessage = "This number is not registered in HearMeOut. Sign up for it."
                } else {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}

private struct LoginTextField: View {
    let symbol: String
    let placeholder: String
    @Binding var text: String
    var keyboard: UIKeyboardType
    let focusBinding: FocusState<SignupInputField?>.Binding
    let focusValue: SignupInputField

    private let fieldColor = Color(red: 217.0 / 255.0, green: 217.0 / 255.0, blue: 217.0 / 255.0)

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Color(red: 142.0 / 255.0, green: 142.0 / 255.0, blue: 147.0 / 255.0))
                .frame(width: 23)
            TextField(placeholder, text: $text, prompt: Text(placeholder).foregroundColor(Color(uiColor: .systemGray)))
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(.black)
                .keyboardType(keyboard)
                .textContentType(focusValue == .name ? .name : .telephoneNumber)
                .textInputAutocapitalization(focusValue == .name ? .words : .never)
                .autocorrectionDisabled()
                .focused(focusBinding, equals: focusValue)
        }
        .padding(.horizontal, 20)
        .frame(height: 51)
        .background(fieldColor, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// Shared four-digit SMS verification page used by both account creation and phone sign-in.
struct PhoneOTPVerificationView: View {
    @ObservedObject var auth: AuthService
    let phone: String
    let displayName: String?
    let shouldCreateUser: Bool
    var isPhoneChange = false
    let onBack: () -> Void
    let onVerified: () -> Void
    let onVerificationFailed: (String) -> Void

    @State private var code = ""
    @State private var secondsRemaining = 50
    @State private var countdownID = UUID()
    @State private var isVerifying = false
    @State private var resendError: String?
    @FocusState private var codeFieldFocused: Bool
    @State private var isKeyboardVisible = false
    @State private var codeFieldFrame = CGRect.zero

    private let blue = Color(red: 0, green: 136.0 / 255.0, blue: 1)
    private let background = Color(red: 227.0 / 255.0, green: 227.0 / 255.0, blue: 227.0 / 255.0)
    private let disabledButton = Color(red: 209.0 / 255.0, green: 209.0 / 255.0, blue: 214.0 / 255.0)
    private let disabledButtonText = Color(red: 174.0 / 255.0, green: 174.0 / 255.0, blue: 178.0 / 255.0)

    var body: some View {
        GeometryReader { _ in
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    Text("Verify your number")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(.black)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .frame(height: 38)

                Text("Please enter the 6-digit security code we just sent you at \(maskedPhone)")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(Color(red: 142.0 / 255.0, green: 142.0 / 255.0, blue: 142.0 / 255.0))
                    .multilineTextAlignment(.center)
                    .frame(width: 305, height: 34)
                    .padding(.top, isKeyboardVisible ? 16 : 14)

                ZStack {
                    VStack(spacing: 12) {
                        ForEach(0..<2, id: \.self) { row in
                            HStack(spacing: 16) {
                                ForEach(0..<3, id: \.self) { column in
                                    let index = row * 3 + column
                                    otpCell(at: index)
                                }
                            }
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { codeFieldFocused = true }

                    TextField("Verification code", text: $code)
                        .keyboardType(.default)
                        .textContentType(.oneTimeCode)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($codeFieldFocused)
                        .frame(width: 1, height: 1)
                        .opacity(0.01)
                        .accessibilityLabel("Six-digit verification code")
                        .onChange(of: code) { _, newValue in
                            let digits = String(newValue.filter(\.isNumber).prefix(6))
                            if digits != newValue { code = digits }
                        }
                }
                .frame(width: 224, height: 140)
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: OTPCodeFramePreferenceKey.self,
                            value: proxy.frame(in: .named("otpVerification"))
                        )
                    }
                }
                .padding(.top, 36)

                if let resendError {
                    Text(resendError)
                        .font(.system(size: 13))
                        .foregroundStyle(.red)
                        .padding(.top, 12)
                }

                Button(action: verifyCode) {
                    Text(isVerifying ? "Verifying…" : "Continue")
                        .font(.system(size: 16, weight: code.count == 6 ? .semibold : .regular))
                        .foregroundStyle(code.count == 6 ? .white : disabledButtonText)
                        .frame(maxWidth: .infinity)
                        .frame(height: 51)
                        .background(code.count == 6 ? blue : disabledButton, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .disabled(code.count != 6 || isVerifying)
                .padding(.top, 40)

                Group {
                    if secondsRemaining > 0 {
                        (Text("Resend code in ") + Text("\(secondsRemaining)").foregroundColor(blue) + Text(" secs"))
                            .font(.system(size: 16, weight: .regular))
                    } else {
                        Button("Resend code", action: resendCode)
                            .font(.system(size: 16, weight: .regular))
                            .foregroundStyle(blue)
                    }
                }
                .frame(width: 181)
                .padding(.top, isKeyboardVisible ? 24 : 20)
                }
                .padding(.horizontal, 29)
                .padding(.top, isKeyboardVisible ? 36 : 147)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

                Button {
                    codeFieldFocused = false
                    onBack()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(.black)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to sign up or log in")
                .padding(.leading, 20)
                .padding(.top, 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(background)
            .contentShape(Rectangle())
            .coordinateSpace(name: "otpVerification")
            .onPreferenceChange(OTPCodeFramePreferenceKey.self) { codeFieldFrame = $0 }
            .simultaneousGesture(
                SpatialTapGesture(coordinateSpace: .named("otpVerification"))
                    .onEnded { tap in
                        codeFieldFocused = codeFieldFrame.contains(tap.location)
                    }
            )
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                isKeyboardVisible = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                isKeyboardVisible = false
            }
            .animation(.easeInOut(duration: 0.25), value: isKeyboardVisible)
        }
        .background(background.ignoresSafeArea())
        .task(id: countdownID) {
            secondsRemaining = 50
            while secondsRemaining > 0 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                secondsRemaining -= 1
            }
        }
    }

    private func otpCell(at index: Int) -> some View {
        let highlightedIndex = min(code.count, 5)
        let isHighlighted = codeFieldFocused && index == highlightedIndex
        return ZStack {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(red: 217.0 / 255.0, green: 217.0 / 255.0, blue: 217.0 / 255.0))
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(isHighlighted ? blue : .clear, lineWidth: isHighlighted ? 2 : 0)
                }
                .shadow(color: .black.opacity(0.25), radius: 1, x: 0, y: 1)
            if index < code.count {
                Text(String(Array(code)[index]))
                    .font(.system(size: 32, weight: .medium))
                    .foregroundStyle(.black)
            } else if isHighlighted {
                Capsule()
                    .fill(blue)
                    .frame(width: 1.5, height: 28)
            }
        }
        .frame(width: 64, height: 64)
        .contentShape(Rectangle())
    }

    private var maskedPhone: String {
        let digits = phone.filter(\.isNumber)
        if phone.hasPrefix("+91"), digits.count >= 7 {
            return "+91 \(digits.dropFirst(2).prefix(5)) *****"
        }
        let visible = String(digits.prefix(max(0, digits.count - 5)))
        return "+\(visible) *****"
    }

    private func verifyCode() {
        guard code.count == 6 else { return }
        codeFieldFocused = false
        isVerifying = true
        Task {
            defer { isVerifying = false }
            do {
                if isPhoneChange {
                    try await auth.verifyPhoneChangeOTP(phone: phone, code: code)
                } else {
                    try await auth.verifyPhoneOTP(phone: phone, code: code)
                }
                onVerified()
            } catch {
                onVerificationFailed("The code could not be verified. Please sign in or try creating your account again.")
            }
        }
    }

    private func resendCode() {
        Task {
            resendError = nil
            do {
                if isPhoneChange {
                    try await auth.sendPhoneChangeOTP(phone: phone)
                } else {
                    try await auth.sendPhoneOTP(phone: phone, displayName: displayName, shouldCreateUser: shouldCreateUser)
                }
                countdownID = UUID()
            } catch {
                resendError = error.localizedDescription
            }
        }
    }
}
private struct SignupTextField: View {
    let symbol: String
    let placeholder: String
    @Binding var text: String
    var keyboard: UIKeyboardType = .default
    var focusBinding: FocusState<SignupInputField?>.Binding? = nil
    var focusValue: SignupInputField? = nil

    private let fieldColor = Color(red: 0.85, green: 0.85, blue: 0.85)

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Color(uiColor: .systemGray))
                .frame(width: 22)
            editableField
        }
        .padding(.horizontal, 20)
        .frame(height: 51)
        .background(fieldColor, in: Capsule())
        .overlay { Capsule().stroke(Color.white.opacity(0.25), lineWidth: 1) }
        .shadow(color: .black.opacity(0.14), radius: 1, y: 2)
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: SignupFieldFramePreferenceKey.self,
                    value: focusValue.map { [$0: proxy.frame(in: .named("signupScreen"))] } ?? [:]
                )
            }
        }
    }

    @ViewBuilder
    private var editableField: some View {
        let field = TextField(placeholder, text: $text, prompt: Text(placeholder).foregroundColor(Color(uiColor: .systemGray)))
            .font(.system(size: 17, weight: .regular))
            .foregroundStyle(.black)
            .keyboardType(keyboard)
            .textContentType(symbol == "person.fill" ? .name : .telephoneNumber)
            .textInputAutocapitalization(symbol == "person.fill" ? .words : .never)
            .autocorrectionDisabled()

        if let focusBinding, let focusValue {
            field.focused(focusBinding, equals: focusValue)
        } else {
            field
        }
    }
}
