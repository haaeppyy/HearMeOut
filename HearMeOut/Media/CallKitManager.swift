import AVFoundation
import CallKit
import Foundation

/// Wraps `CXProvider` + `CXCallController` for the outgoing-call lifecycle.
///
/// Ownership is deliberately simple for this prototype:
/// - `provider(_:perform:)` for a `CXStartCallAction` joins the Agora channel,
///   fulfilling the action and reporting the "connecting" state.
/// - `startCall`/`endCall` are triggered by the view model; the provider delegate
///   does the actual Agora work so CallKit's ordering is respected.
///
/// Incoming-call plumbing is deliberately absent here — see `PushKitManager`.
/// Wraps `CXProvider` + `CXCallController` for the outgoing-call lifecycle.
///
/// Deliberately engine-agnostic now — it used to call `agora?.leaveChannel()`
/// directly from its own CXProviderDelegate callback, which worked only
/// because every call was an Agora call. That breaks once PSTN calls go
/// through Twilio's SDK instead. Media teardown and audio-session
/// activation/deactivation are now closures the active engine sets, not a
/// hardcoded Agora reference — Twilio's own docs are explicit that audio
/// device enable/disable must happen inside `didActivate`/`didDeactivate`,
/// so this needs to be real plumbing, not a no-op comment.
final class CallKitManager: NSObject, CXProviderDelegate {

    private static let appName = "EchoSign"

    private let provider: CXProvider
    private let callController = CXCallController()

    private(set) var activeCallUUID: UUID?

    /// Invoked when CallKit asks us to tear the call down (user ended it from
    /// the CallKit in-call UI, provider reset, etc.) — the active engine sets
    /// this to whatever actually releases its media (Agora's leaveChannel,
    /// Twilio's TVOCall.disconnect, etc.).
    var onTeardownMedia: (() -> Void)?

    /// Fired from `provider(_:didActivate:)` — Twilio's SDK requires enabling
    /// its audio device exactly here, not at connect time, or audio can come
    /// up in the wrong state. Agora's engine currently no-ops this.
    var onAudioSessionActivated: ((AVAudioSession) -> Void)?

    /// Fired from `provider(_:didDeactivate:)` — same requirement in reverse.
    var onAudioSessionDeactivated: ((AVAudioSession) -> Void)?

    /// Invoked when CallKit asks us to tear the call down (user ended it from the
    /// CallKit in-call UI, provider reset, etc.). The view model uses this to sync UI.
    var onCallEndedByCallKit: ((UUID) -> Void)?

    /// Invoked after CallKit resets its provider. The coordinator must clean
    /// up any active media and pending incoming-call state.
    var onProviderReset: (() -> Void)?

    /// Surfaced when a CallKit transaction is rejected by the OS (e.g. stale call
    /// state). The view model shows this so failures are visible, not silent.
    var onCallKitError: ((String) -> Void)?

    /// Fired when the user answers an incoming call from the CallKit UI —
    /// the view model uses this to actually join Agora, since CallKit only
    /// knows about the call's existence, not how to join its media.
    /// The owner completes this after it has obtained the callee token and
    /// successfully initiated the media join.
    var onAnswerCall: ((UUID, @escaping (Bool) -> Void) -> Void)?

    override init() {
        // Provider name comes from the app (CFBundleDisplayName); localizedName
        // is get-only since iOS 14.
        let configuration = CXProviderConfiguration()
        configuration.supportsVideo = false
        configuration.maximumCallGroups = 1
        configuration.maximumCallsPerCallGroup = 1
        configuration.supportedHandleTypes = [.generic]

        self.provider = CXProvider(configuration: configuration)
        super.init()

        provider.setDelegate(self, queue: .main)
    }

    // MARK: - Outgoing call control (called by the view model)

    func startCall(callId: String, displayName: String) {
        guard activeCallUUID == nil else { return }

        endStaleCalls()

        guard let uuid = UUID(uuidString: callId) else {
            onCallKitError?("Call ID was not a UUID")
            return
        }
        activeCallUUID = uuid
        outgoingCallUUID = uuid

        let handle = CXHandle(type: .generic, value: displayName)
        let startAction = CXStartCallAction(call: uuid, handle: handle)
        startAction.isVideo = false

        request(CXTransaction(action: startAction))
    }

    /// End any calls CallKit still believes are active (left behind by previous
    /// sessions that force-quit mid-call). With `maximumCallsPerCallGroup = 1`
    /// a stale call otherwise makes every new start transaction fail.
    private func endStaleCalls() {
        for call in callController.callObserver.calls {
            guard call.uuid != activeCallUUID else { continue }
            print("[CallKit] ending stale call \(call.uuid)")
            request(CXTransaction(action: CXEndCallAction(call: call.uuid)))
        }
    }

    func endCall() {
        guard let uuid = activeCallUUID else { return }
        request(CXTransaction(action: CXEndCallAction(call: uuid)))
    }

    /// Report the call as connected once the local user has joined the channel
    /// (fires when `AgoraService` reports `didJoinChannel`).
    func reportConnected() {
        guard let uuid = activeCallUUID, outgoingCallUUID == uuid else { return }
        provider.reportOutgoingCall(with: uuid, connectedAt: Date())
    }

    private var outgoingCallUUID: UUID?

    /// Report a failed call (e.g. Agora join / connection error).
    func reportCallFailed() {
        guard let uuid = activeCallUUID else { return }
        provider.reportCall(with: uuid, endedAt: Date(), reason: .failed)
        activeCallUUID = nil
    }

    func reportRemoteEnded(uuid: UUID) {
        guard activeCallUUID == uuid else { return }
        provider.reportCall(with: uuid, endedAt: Date(), reason: .remoteEnded)
        activeCallUUID = nil
        outgoingCallUUID = nil
    }

    // MARK: - Incoming call control (called by PushKitManager)

    /// Reports an incoming call to CallKit, showing the native incoming-call
    /// UI. `completion` fires once CallKit has processed the report — call
    /// PushKit's own completion handler from inside it, per Apple's
    /// requirement that `reportNewIncomingCall` be answered promptly.
    func reportIncomingCall(uuid: UUID, callerName: String, completion: @escaping (Error?) -> Void) {
        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: callerName)
        update.localizedCallerName = callerName
        update.hasVideo = false

        guard activeCallUUID == nil || activeCallUUID == uuid else {
            // Busy case: still report the incoming call so PushKit contract is satisfied,
            // then immediately end it with .unanswered. Do NOT change activeCallUUID.
            provider.reportNewIncomingCall(with: uuid, update: update) { [weak self] _ in
                guard let self else { return }
                self.provider.reportCall(with: uuid, endedAt: Date(), reason: .unanswered)
                completion(NSError(domain: "CallKitManager", code: 100, userInfo: [NSLocalizedDescriptionKey: "Another call is already active"]))
            }
            return
        }
        endStaleCalls()
        activeCallUUID = uuid

        provider.reportNewIncomingCall(with: uuid, update: update) { [weak self] error in
            if let error {
                print("[CallKit] reportNewIncomingCall failed: \(error)")
                let ns = error as NSError
                let isDuplicate = ns.domain == CXErrorDomainIncomingCall
                    && ns.code == CXErrorCodeIncomingCallError.callUUIDAlreadyExists.rawValue
                if !isDuplicate {
                    self?.activeCallUUID = nil
                    self?.outgoingCallUUID = nil
                }
            }
            completion(error)
        }
    }

    private func request(_ transaction: CXTransaction) {
        callController.request(transaction) { [weak self] error in
            if let error {
                print("[CallKit] transaction error: \(error)")
                self?.onCallKitError?(error.localizedDescription)
            }
        }
    }

    // MARK: - CXProviderDelegate

    func providerDidReset(_ provider: CXProvider) {
        print("[CallKit] providerDidReset")
        onTeardownMedia?()
        onProviderReset?()
        activeCallUUID = nil
        outgoingCallUUID = nil
    }

    func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        // The Agora join is owned by CallViewModel, not CallKit — CallKit's
        // transaction can be rejected or reset independently of the media call.
        provider.reportOutgoingCall(with: action.callUUID, startedConnectingAt: Date())
        action.fulfill()
    }

    func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        let uuid = action.callUUID
        onTeardownMedia?()
        action.fulfill()
        onCallEndedByCallKit?(uuid)
        activeCallUUID = nil
        outgoingCallUUID = nil
    }

    func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        onAudioSessionActivated?(audioSession)
    }

    func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        onAudioSessionDeactivated?(audioSession)
        // Baseline reset stays here regardless of which engine was active,
        // so a stale category never leaks into the next call.
        try? audioSession.setCategory(
            .playAndRecord,
            mode: .voiceChat,
            options: [.allowBluetoothHFP, .defaultToSpeaker]
        )
        try? audioSession.setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - CXProviderDelegate stubs for interactions we don't support yet

    func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        // CallKit must not be told that the answer succeeded before the app
        // has obtained credentials and initiated the media join.
        guard let onAnswerCall else {
            action.fail()
            return
        }

        onAnswerCall(action.callUUID) { success in
            if success {
                action.fulfill()
            } else {
                action.fail()
            }
        }
    }

    func provider(_ provider: CXProvider, perform action: CXSetHeldCallAction) {
        action.fulfill()
    }

    func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        action.fulfill()
    }

    func provider(_ provider: CXProvider, perform action: CXPlayDTMFCallAction) {
        action.fulfill()
    }

    func provider(_ provider: CXProvider, perform action: CXSetGroupCallAction) {
        action.fulfill()
    }
}
