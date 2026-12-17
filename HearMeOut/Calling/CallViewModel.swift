import AVFoundation
import Combine
import Foundation

/// Single source of truth for the call screen. Owns and coordinates
/// `AgoraService`, `CallKitManager`, `CaptionService`, and the active
/// `CallEngine`, translating their events into the `@Published` state
/// the UI binds to.
@MainActor
final class CallViewModel: ObservableObject, Identifiable {

    let id = UUID()

    @Published var callState: CallState = .idle
    @Published var captionLog: [CaptionService.CaptionLine] = []

    /// The conversation so far: what was typed and what was heard, in the
    /// order it happened.
    @Published private(set) var transcriptSegments: [TranscriptSegment] = []

    @Published var inputText = ""
    @Published var isMuted = false
    @Published var isSpeakerOn = false
    @Published private(set) var isRecording = false
    @Published private(set) var recordingStartedAt: Date?
    @Published private(set) var needsTranscriptSaveDecision = false
    /// Whether the loudspeaker route is selected. Calls start on the
    /// receiver/earpiece; the Audio screen's Speaker control enables it.
    @Published var isRemoteAudioAudible = true
    @Published var errorMessage: String?

    @Published private(set) var remoteUid: UInt?

    /// When the call actually connected. The screens read their timer from
    /// this, so a call that is still ringing does not show a duration that
    /// is quietly counting up from the moment it was placed.
    @Published private(set) var connectedAt: Date?

    /// The backend's id for this call, once it exists.
    @Published private(set) var callId: String?

    // TypeAndSpeakController state — re-subscribed whenever the engine changes.
    @Published var isSpeaking = false
    @Published var highlightedRange: NSRange?
    @Published var spokenText: String = ""

    let otherPartyDisplayName: String

    /// The other party's phone number, when the call was placed from a
    /// contact the app knows.
    var otherPartyPhone: String?

    /// The other party's user id on the server.
    var otherPartyRemoteUserID: String?

    /// Which side this device was on.
    var direction: CallDirection = .outgoing

    /// Which skin the call is on: "audio" or "text". The container sets this
    /// so the history row records how the call was actually made.
    var callMode: String = "audio"
    private var usedTextMode = false
    private var isTextModeActive = false
    private var interfaceConfigured = false
    private var recordingFilePath: String?
    private var recordingDuration: TimeInterval?
    private var pendingPostCallSummary: CallSummary?

    /// Fired once when the call is over, with everything worth keeping.
    var onCallEnded: ((CallSummary) -> Void)?

    /// Supplies the transcript to save with the call.
    ///
    /// The text skin sets this once the user has said whether they want to
    /// keep the conversation. It is `nil` when there is nothing to save.
    var transcriptProvider: (() -> [TranscriptSegment])?

    /// The conversation store. It is not observable on its own — the view
    /// model publishes its contents.
    private let transcriptStore = TranscriptStore()

    /// The language captions and text-to-speech use.
    ///
    /// English (India) by default; the user's profile picks the rest.
    var language: String = "en-IN"
    private var voiceIdentifier: String?

    private let agora: AgoraService
    private let callKit: CallKitManager
    let captionService: CaptionService
    private let signaling: CallSignalingClient
    private let rtmFactory: () -> AgoraRtmService

    private var engine: CallEngine?
    private var cancellables = Set<AnyCancellable>()
    private var engineCancellables = Set<AnyCancellable>()

    /// When the call was placed.
    private var startedAt: Date?
    /// Guards against emitting the summary twice — the engine's end event and
    /// the user's own "hang up" can both arrive for the same call.
    private var hasFinished = false
    private var ringTimeoutTask: Task<Void, Never>?

    /// Dependency-injected initializer for testing or when the full stack
    /// is assembled externally.
    init(
        otherPartyDisplayName: String,
        agora: AgoraService,
        callKit: CallKitManager,
        captionService: CaptionService,
        signaling: CallSignalingClient,
        rtmFactory: @escaping () -> AgoraRtmService
    ) {
        self.otherPartyDisplayName = otherPartyDisplayName
        self.agora = agora
        self.callKit = callKit
        self.captionService = captionService
        self.signaling = signaling
        self.rtmFactory = rtmFactory
        wire()
    }

    // MARK: - Public API

    func startCall(target: CallTarget) {
        guard callState == .idle else { return }

        let engine: CallEngine
        switch target {
        case .contact:
            engine = VoIPCallEngine(
                agora: agora,
                callKit: callKit,
                rtm: rtmFactory(),
                signaling: signaling
            )
        }
        self.engine = engine
        subscribe(to: engine)
        subscribe(toTypeAndSpeak: engine.typeAndSpeak)
        engine.setVoiceIdentifier(voiceIdentifier)

        startedAt = Date()
        connectedAt = nil
        hasFinished = false
        callState = .connecting
        ringTimeoutTask?.cancel()
        ringTimeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 45_000_000_000)
            guard !Task.isCancelled, let self, self.direction == .outgoing,
                  self.connectedAt == nil, self.callState != .ended else { return }
            self.engine?.stopForRemoteEnd()
            self.callState = .ended
            self.finish(outcome: .cancelled)
        }
        AVAudioApplication.requestRecordPermission { _ in }

        Task {
            do {
                try await engine.start(target: target)
            } catch {
                if !(usedTextMode && connectedAt == nil) {
                    errorMessage = error.localizedDescription
                }
                callState = .failed(error.localizedDescription)
                finish(outcome: .failed)
            }
        }
    }

    func endCall() {
        guard callState != .idle, callState != .ended else { return }
        stopRecording()
        engine?.end()
        callState = .ended
        // We hung up. If the call had not connected yet, that is a cancelled
        // call on this side — the callee's side is a missed one, which the
        // server records and the history reconcile picks up.
        finish(outcome: connectedAt == nil ? .cancelled : .completed)
    }

    /// Answers an incoming call — called by `AppCallCoordinator` once the
    /// user answers from the native CallKit UI. Skips straight to
    /// `VoIPCallEngine.answerIncoming`, bypassing `startCall`'s
    /// `signaling.createCall` since the caller already created the call;
    /// this device just needs its own join token.
    func answerIncomingCall(callId: String) {
        guard callState == .idle else { return }

        let engine = VoIPCallEngine(agora: agora, callKit: callKit, rtm: rtmFactory(), signaling: signaling)
        self.engine = engine
        subscribe(to: engine)
        subscribe(toTypeAndSpeak: engine.typeAndSpeak)
        engine.setVoiceIdentifier(voiceIdentifier)

        startedAt = Date()
        connectedAt = nil
        hasFinished = false
        direction = .incoming
        callState = .connecting
        AVAudioApplication.requestRecordPermission { _ in }

        Task {
            do {
                try await engine.answerIncoming(callId: callId)
            } catch {
                if !(usedTextMode && connectedAt == nil) {
                    errorMessage = error.localizedDescription
                }
                callState = .failed(error.localizedDescription)
                finish(outcome: .failed)
            }
        }
    }

    func toggleMute() {
        engine?.toggleMute()
        // Read back rather than blindly flip — `isMuted` here previously
        // tracked itself independently of what the engine actually did,
        // which could silently drift (e.g. TTS ducking ending mid-call
        // would leave this stale). The engine's MicDuckCoordinator is now
        // the single source of truth.
        isMuted = engine?.isMuted ?? isMuted
    }

    func toggleSpeaker() {
        let requested = !isSpeakerOn
        engine?.setSpeakerphone(requested)
        isSpeakerOn = engine?.isSpeakerOn ?? requested
    }

    func setRemoteAudioAudible(_ audible: Bool) {
        isRemoteAudioAudible = audible
        engine?.setRemoteAudioAudible(audible)
    }

    /// Applies a server-side terminal state without sending a duplicate end
    /// mutation from this device.
    func handleRemoteCallStatus(_ status: String, callId: String) {
        guard direction == .outgoing,
              (self.callId ?? engine?.callId) == callId,
              connectedAt == nil,
              callState != .ended else { return }
        let outcome: CallOutcome
        switch status {
        case "declined": outcome = .declined
        case "missed": outcome = .missed
        case "ended": outcome = .completed
        default: return
        }
        engine?.stopForRemoteEnd()
        callState = .ended
        finish(outcome: outcome)
    }

    /// Applies the initial call interface before its view is displayed.
    func setInitialInterface(isTextMode: Bool) {
        guard !interfaceConfigured else { return }
        interfaceConfigured = true
        usedTextMode = isTextMode
        isTextModeActive = isTextMode
        callMode = isTextMode ? "text" : "audio"
        engine?.setMicrophoneCaptureMuted(isTextMode)
        if isTextMode, callState == .connected { startCaptionsIfNeeded() }
    }

    /// Keeps captions and recording aligned with the currently visible interface.
    func setInterfaceMode(isTextMode: Bool) {
        guard isTextModeActive != isTextMode else { return }
        isTextModeActive = isTextMode
        if isTextMode { usedTextMode = true }
        callMode = isTextMode ? "text" : "audio"
        engine?.setMicrophoneCaptureMuted(isTextMode)
        if isTextMode {
            stopRecording()
            captionService.stop()
            if callState == .connected { startCaptionsIfNeeded() }
        } else {
            captionService.stop()
        }
    }

    func toggleRecording() {
        if isRecording {
            stopRecording()
            return
        }
        guard callState == .connected, !isTextModeActive,
              let path = engine?.startRecording() else { return }
        recordingFilePath = path
        recordingStartedAt = Date()
        isRecording = true
    }

    private func stopRecording() {
        guard isRecording else { return }
        engine?.stopRecording()
        if let recordingStartedAt {
            recordingDuration = max(1, Date().timeIntervalSince(recordingStartedAt))
        }
        isRecording = false
        recordingStartedAt = nil
    }

    func resolveTranscriptSaveDecision(save: Bool) {
        guard let summary = pendingPostCallSummary else { return }
        let segments = save ? transcriptStore.segments : []
        transcriptProvider = { segments }
        pendingPostCallSummary = nil
        needsTranscriptSaveDecision = false
        onCallEnded?(summary)
    }

    /// Both engines now handle this identically — sender-side synthesis,
    /// injected into the outgoing track.
    func sendTypedText() {
        let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, callState == .connected, isTextModeActive else { return }
        transcriptStore.appendTyped(text: text, speaker: .me)
        publishTranscript()
        engine?.sendTypedText(text)
        inputText = ""
    }

    /// Sets the language used for captions and for speech synthesis.
    func setLanguage(_ language: String) {
        self.language = language
        captionService.language = language
        engine?.setLanguage(language)
    }

    func setVoiceIdentifier(_ identifier: String?) {
        voiceIdentifier = identifier
        engine?.setVoiceIdentifier(identifier)
    }

    /// The pause/stop button the View exposes next to the highlighted text.
    /// Authoritative — nothing already queued past this call reaches the
    /// far end, regardless of which engine is active.
    func stopSpeaking() {
        engine?.stopSpeaking()
    }

    // MARK: - Wiring

    private func wire() {
        agora.onPlaybackPCM = { [weak self] pointer, samplesPerChannel, channels in
            self?.captionService.appendRemotePCM(
                pointer: pointer,
                samplesPerChannel: samplesPerChannel,
                channels: channels
            )
        }

        captionService.$lines
            .receive(on: DispatchQueue.main)
            .sink { [weak self] lines in
                guard let self else { return }
                self.captionLog = lines
                guard self.isTextModeActive else { return }
                // The captions are the other person's words; they belong in
                // the conversation too.
                self.transcriptStore.updateCaptions(lines)
                self.publishTranscript()
            }
            .store(in: &cancellables)

        captionService.onError = { [weak self] message in self?.errorMessage = message }
        // Deliberately NOT wiring callKit.onCallEndedByCallKit here anymore
        // — when this CallViewModel is constructed via AppCallCoordinator
        // (the production path), the coordinator is the single owner of
        // that closure, since it also has to notify PushKitManager for
        // calls that were declined before ever reaching a CallViewModel.
        // A standalone CallViewModel (tests, EngineTestView) won't get
        // "CallKit-ended -> endCall()" for free — wire it manually in that
        // context if needed.
        callKit.onCallKitError = { [weak self] message in
            guard let self, self.isTextModeActive else { return }
            if self.errorMessage == nil {
                self.errorMessage = "CallKit error: \(message)"
            }
        }
    }

    // MARK: - Engine subscriptions

    private func subscribe(toTypeAndSpeak controller: TypeAndSpeakController) {
        controller.$isSpeaking.receive(on: DispatchQueue.main).assign(to: &$isSpeaking)
        controller.$highlightedRange.receive(on: DispatchQueue.main).assign(to: &$highlightedRange)
        controller.$currentText.receive(on: DispatchQueue.main).assign(to: &$spokenText)
    }

    private func subscribe(to engine: CallEngine) {
        engineCancellables.removeAll()
        isSpeakerOn = engine.isSpeakerOn
        engine.setMicrophoneCaptureMuted(isTextModeActive)
        engine.setRemoteAudioAudible(isRemoteAudioAudible)

        // Exact text from the other side, over the data stream.
        engine.textChannel?.onText = { [weak self] text in
            guard let self, self.isTextModeActive else { return }
            self.transcriptStore.appendRemoteText(text)
            self.publishTranscript()
        }

        engine.eventPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] event in
                guard let self else { return }
                switch event {
                case .connecting:
                    self.callState = .connecting
                case .ringing:
                    self.callState = .ringing
                case .reconnecting:
                    self.callState = .reconnecting
                case .connected:
                    self.markConnected()
                case .remoteJoined(let uid):
                    self.remoteUid = uid
                    self.markConnected()
                case .ended:
                    self.callState = .ended
                    // The other side hung up. If it never connected, that is
                    // a missed call on this side.
                    self.finish(outcome: self.connectedAt == nil ? .missed : .completed)
                case .failed(let message):
                    self.callState = .failed(message)
                    if !(self.usedTextMode && self.connectedAt == nil) {
                        self.errorMessage = message
                    }
                    self.finish(outcome: .failed)
                }
            }
            .store(in: &engineCancellables)
    }

    // MARK: - Internals

    /// Publishes the conversation after it has changed.
    private func publishTranscript() {
        transcriptSegments = transcriptStore.segments
    }

    /// Stops recognition and synchronously rebuilds the transcript from the
    /// flushed caption lines before the coordinator is allowed to save or
    /// destroy this call's view model. Every end path goes through `finish`,
    /// including remote Agora termination and CallKit teardown.
    private func flushCaptions() {
        captionService.stop()
        transcriptStore.updateCaptions(captionService.lines)
        publishTranscript()
    }

    private func markConnected() {
        callState = .connected
        if connectedAt == nil {
            connectedAt = Date()
        }
        callId = engine?.callId
        if isTextModeActive { startCaptionsIfNeeded() }
    }

    /// Emits the summary for this call, once.
    private func finish(outcome: CallOutcome) {
        ringTimeoutTask?.cancel()
        ringTimeoutTask = nil
        flushCaptions()
        guard !hasFinished else { return }
        stopRecording()
        hasFinished = true
        engine?.end()
        let now = Date()
        let summary = CallSummary(
            callId: callId ?? engine?.callId,
            otherPartyDisplayName: otherPartyDisplayName,
            otherPartyPhone: otherPartyPhone,
            otherPartyRemoteUserID: otherPartyRemoteUserID,
            direction: direction,
            callMode: callMode,
            startedAt: startedAt ?? now,
            connectedAt: connectedAt,
            endedAt: now,
            outcome: outcome,
            recordingFilePath: recordingFilePath,
            recordingDuration: recordingDuration
        )
        // Only ask to save when there is an actual conversation to keep. This
        // is based on transcript content, not on `usedTextMode` — a call that
        // started in text mode but was switched to audio ends with an empty
        // transcript, and prompting to save nothing is misleading.
        let hasTranscript = !transcriptStore.segments.isEmpty
        if Self.shouldOfferSavePrompt(connectedAt: connectedAt, hasTranscript: hasTranscript) {
            pendingPostCallSummary = summary
            needsTranscriptSaveDecision = true
        } else if usedTextMode, connectedAt == nil {
            // Keep a failed text-mode call on screen long enough to show this
            // as a received-side message, then let the normal end-of-call
            // cleanup persist the attempted call and dismiss the UI.
            transcriptStore.appendRemoteText(
                "The person you’re calling is busy or the call can’t be connected"
            )
            publishTranscript()
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                self?.onCallEnded?(summary)
            }
        } else {
            onCallEnded?(summary)
        }
    }

    /// Whether a finished call should offer to save its conversation.
    ///
    /// Pure and side-effect free so the rule can be tested without standing up
    /// a live call: only a call that actually connected and captured at least
    /// one transcript line is worth prompting for.
    nonisolated static func shouldOfferSavePrompt(connectedAt: Date?, hasTranscript: Bool) -> Bool {
        connectedAt != nil && hasTranscript
    }

    private func startCaptionsIfNeeded() {
        guard isTextModeActive else { return }
        guard !captionService.isListening else { return }
        captionService.setSource(.remote)
        Task {
            guard await captionService.prepare() else { return }
            guard isTextModeActive, callState == .connected else { return }
            captionService.start()
        }
    }
}
