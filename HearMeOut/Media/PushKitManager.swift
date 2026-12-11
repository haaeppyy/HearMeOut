import CallKit
import Foundation
import PushKit

/// Was a fully untouched stub the entire session — never instantiated
/// anywhere in the app, `register()` did nothing, `didReceiveIncomingPushWith`
/// had no body. That meant incoming calls could never work regardless of
/// whether the backend push-sending was real, since nothing on-device was
/// listening. Implemented for real here.
final class PushKitManager: NSObject {

    private struct PendingIncomingCall {
        let callId: String
        let callerId: String
        let callerName: String
        let callerPhone: String?
    }

    private let registry = PKPushRegistry(queue: .main)
    private let callKit: CallKitManager
    private let signaling: CallSignalingClient

    /// Keyed by the CallKit UUID `reportIncomingCall` was given — lets
    /// `CallKitManager.onAnswerCall` (which only knows the UUID) be
    /// resolved back to the actual `callId` the backend needs.
    private var pendingCalls: [UUID: PendingIncomingCall] = [:]
    private var latestPushToken: String?

    /// Fired once the user answers from the CallKit UI, with enough info
    /// for whoever owns call-engine lifecycle (`CallViewModel`) to actually
    /// join the call.
    var onIncomingCallAnswered: ((_ callId: String, _ callerId: String, _ callerName: String, _ callerPhone: String?, _ completion: @escaping (Bool) -> Void) -> Void)?

    /// Lets the app-wide coordinator deduplicate a PushKit arrival against a
    /// Realtime delivery before either route presents CallKit.
    var onIncomingCallReceived: ((_ callId: String) -> Bool)?

    init(callKit: CallKitManager, signaling: CallSignalingClient) {
        self.callKit = callKit
        self.signaling = signaling
        super.init()

        registry.delegate = self
        callKit.onAnswerCall = { [weak self] uuid, completion in
            guard let self, let pending = self.pendingCalls[uuid] else {
                print("[PushKit] Answer requested for unknown pending call \(uuid)")
                completion(false)
                return
            }
            self.pendingCalls.removeValue(forKey: uuid)
            self.onIncomingCallAnswered?(
                pending.callId,
                pending.callerId,
                pending.callerName,
                pending.callerPhone,
                completion
            )
        }
        // Deliberately NOT wiring callKit.onCallEndedByCallKit here — it's
        // a single closure property, and CallViewModel/AppCallCoordinator
        // also needs to react to the same event (to reset UI state). Two
        // independent assignments to the same property silently clobber
        // each other; AppCallCoordinator owns that wiring and calls
        // `handleCallEnded()` below explicitly instead.
    }

    /// Call from wherever `callKit.onCallEndedByCallKit` is centrally
    /// wired (see `AppCallCoordinator`), for the case CallViewModel alone
    /// can't handle: a call that was never answered (declined or timed
    /// out) has no `CallViewModel`/engine tracking it at all — only this
    /// class's `pendingCalls` knows it exists, so only this class can tell
    /// the backend it ended.
    func handleCallEnded(uuid: UUID) {
        guard let pending = pendingCalls[uuid] else { return }
        Task { try? await signaling.endCall(callId: pending.callId, outcome: .declined) }
        pendingCalls.removeValue(forKey: uuid)
    }

    /// CallKit can reset without sending an individual end action. End every
    /// unanswered pending call so the backend does not leave them ringing.
    func handleProviderReset() {
        let pending = Array(pendingCalls.values)
        pendingCalls.removeAll()
        for call in pending {
            Task { try? await signaling.endCall(callId: call.callId, outcome: .declined) }
        }
    }

    func handleCallStoppedRinging(callId: String) {
        guard let uuid = UUID(uuidString: callId), pendingCalls[uuid] != nil else { return }
        callKit.reportRemoteEnded(uuid: uuid)
        pendingCalls.removeValue(forKey: uuid)
    }

    /// Call once at app launch (or after sign-in) to start receiving VoIP
    /// pushes.
    func register() {
        registry.desiredPushTypes = [.voIP]
    }

    /// `PKPushRegistry` commonly gives us the token before an auth session
    /// exists. Retain it and retry after successful sign-in instead of
    /// relying on APNs to issue the same token again.
    func registerCurrentToken() {
        guard let latestPushToken else { return }
        sendPushToken(latestPushToken)
    }

    private func sendPushToken(_ token: String) {
        Task {
            do {
                try await signaling.registerPushToken(token)
            } catch {
                // The cache remains intact so the next successful sign-in can retry.
                print("[PushKit] Failed to register push token: \(error.localizedDescription)")
            }
        }
    }

    /// Used by foreground Realtime on a physical device. It deliberately
    /// enters the same pending-call/CallKit path as a real VoIP push.
    func receiveIncomingCall(
        callId: String,
        callerId: String,
        callerName: String,
        callerPhone: String? = nil,
        completion: ((Error?) -> Void)? = nil
    ) {
        guard let uuid = UUID(uuidString: callId) else {
            completion?(NSError(domain: "PushKitManager", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid call ID"]))
            return
        }
        pendingCalls[uuid] = PendingIncomingCall(
            callId: callId,
            callerId: callerId,
            callerName: callerName,
            callerPhone: callerPhone
        )
        callKit.reportIncomingCall(uuid: uuid, callerName: callerName) { [weak self] error in
            if let error {
                let nsError = error as NSError
                let isDuplicate = nsError.domain == CXErrorDomainIncomingCall
                    && nsError.code == CXErrorCodeIncomingCallError.callUUIDAlreadyExists.rawValue
                if !isDuplicate {
                    self?.pendingCalls.removeValue(forKey: uuid)
                }
            }
            completion?(error)
        }
    }
}

extension PushKitManager: PKPushRegistryDelegate {

    func pushRegistry(_ registry: PKPushRegistry, didUpdate pushCredentials: PKPushCredentials, for type: PKPushType) {
        guard type == .voIP else { return }
        let token = pushCredentials.token.map { String(format: "%02x", $0) }.joined()
        latestPushToken = token
        sendPushToken(token)
    }

    func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
        guard type == .voIP else { return }
        latestPushToken = nil
        print("[PushKit] Push token invalidated — incoming calls won't ring until re-registered")
    }

    /// Apple requires `reportNewIncomingCall` to be called before this
    /// method returns (via the completion handler) — deferring or skipping
    /// it risks the app being terminated for violating PushKit's contract,
    /// so every path here calls `completion()`, including malformed
    /// payloads.
    func pushRegistry(
        _ registry: PKPushRegistry,
        didReceiveIncomingPushWith payload: PKPushPayload,
        for type: PKPushType,
        completion: @escaping () -> Void
    ) {
        guard type == .voIP else {
            completion()
            return
        }

        guard let callId = payload.dictionaryPayload["callId"] as? String,
              let callerId = payload.dictionaryPayload["callerId"] as? String else {
            print("[PushKit] Malformed incoming push payload — reporting a generic call so the app doesn't get penalized for a silent push")
            let uuid = UUID()
            callKit.reportIncomingCall(uuid: uuid, callerName: "Unknown caller") { _ in
                completion()
            }
            return
        }

        let callerName = payload.dictionaryPayload["callerName"] as? String ?? "HearMeOut user"
        let callerPhone = payload.dictionaryPayload["callerPhone"] as? String
        // Realtime and PushKit can deliver the same call. Only the first
        // delivery is allowed to create a CallKit call; the duplicate still
        // completes PushKit promptly but does not present another call UI.
        let shouldPresent = onIncomingCallReceived?(callId) ?? true
        guard shouldPresent else {
            completion()
            return
        }
        receiveIncomingCall(
            callId: callId,
            callerId: callerId,
            callerName: callerName,
            callerPhone: callerPhone
        ) { _ in completion() }
    }
}
