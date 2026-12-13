import AVFoundation
import Combine
import Foundation
import Speech

/// Live captions driven by one of two audio sources:
///
/// - `.remote` (default): consumes the remote party's PCM playback frames that
///   `AgoraService` forwards here. This is the product goal — captioning the
///   other speaker — and it keeps the audio session exclusively owned by Agora.
/// - `.local`: taps the on-device microphone via `AVAudioEngine`. Intended mainly
///   for offline testing; while an Agora call is active the two audio paths
///   compete for the same hardware, so `.remote` is the safe default.
///
/// Both paths use `SFSpeechAudioBufferRecognitionRequest`. On-device recognition
/// caps each recognition task at roughly one minute, so the task is restarted
/// seamlessly on a timer.
final class CaptionService: NSObject, ObservableObject {

    override init() {
        super.init()
    }

    enum Source: String, CaseIterable, Identifiable {
        case remote
        case local

        var id: String { rawValue }
    }

    struct CaptionLine: Identifiable, Equatable {
        let id: UUID
        let text: String
        let isFinal: Bool
        /// When this line was first produced, so a saved transcript can
        /// interleave captions and typed messages in the order they actually
        /// happened.
        let timestamp: Date

        init(id: UUID = UUID(), text: String, isFinal: Bool, timestamp: Date = Date()) {
            self.id = id
            self.text = text
            self.isFinal = isFinal
            self.timestamp = timestamp
        }
    }

    enum CaptionError: LocalizedError {
        case recognizerUnavailable

        var errorDescription: String? {
            switch self {
            case .recognizerUnavailable:
                return "Speech recognition isn't available on this device right now."
            }
        }
    }

    @Published private(set) var lines: [CaptionLine] = []
    @Published private(set) var source: Source = .remote
    @Published private(set) var isListening = false

    /// The locale speech recognition runs in.
    ///
    /// Defaults to English (India); the user's profile picks the rest.
    var language: String = "en-IN"

    /// Surfaced to the view model when recognition stops unexpectedly.
    var onError: ((String) -> Void)?

    private let engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?

    /// All access is serialized through `recognitionQueue`; task lifecycle
    /// remains coordinated from the main thread while audio ingestion can
    /// arrive concurrently from Agora or an AVAudioEngine tap.
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    /// All reads and writes of the audio-buffer request happen here. Agora's
    /// audio callback can arrive while a recognition task is being rotated.
    private let recognitionQueue = DispatchQueue(label: "echo.captions.request", qos: .userInitiated)

    /// Identifies the live recognition task; events from superseded tasks
    /// (cancelled during a restart) are dropped by ID instead of corrupting
    /// state or stopping a fresh session.
    private var currentTaskID: UUID?

    private var restartTimer: Timer?
    private var retryTimer: Timer?
    private var partialSilenceTimer: Timer?
    private var retryAttempt = 0
    private let captureQueue = DispatchQueue(label: "echo.captions.capture", qos: .userInitiated)

    // On-device requests are capped at ~1 minute; restart just before then.
    private static let restartInterval: TimeInterval = 55
    private static let partialSilenceInterval: TimeInterval = 1.2
    private static let maximumPartialInterval: TimeInterval = 8
    private static let maximumPartialWords = 25

    // MARK: - Helpers

    private func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    /// All error reporting funnels through here so subscribers can assume main.
    private func reportError(_ message: String) {
        onMain { self.onError?(message) }
    }

    // MARK: - Permissions & availability

    /// Requests all permissions/preconditions once, before any call starts.
    /// Returns `false` (and posts to `onError`) when captions can't run.
    func prepare() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            break
        case .notDetermined:
            let granted = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status == .authorized)
                }
            }
            guard granted else {
                onError?("Speech recognition access is required for captions.")
                return false
            }
        case .denied, .restricted:
            reportError("Speech recognition access is required for captions. You can enable it in Settings.")
            return false
        @unknown default:
            return false
        }

        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            break
        case .undetermined:
            guard await AVAudioApplication.requestRecordPermission() else {
                reportError("Microphone access is required for captions. You can enable it in Settings.")
                return false
            }
        case .denied:
            reportError("Microphone access is required for captions. You can enable it in Settings.")
            return false
        @unknown default:
            return false
        }

        // `prepare` may resume off-main (authorization continuation); keep
        // recognizer state and its delegate assignment on the main thread.
        let recognizerAvailable: Bool = await MainActor.run {
            guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: self.language)), recognizer.isAvailable else {
                self.reportError(CaptionError.recognizerUnavailable.localizedDescription)
                return false
            }
            self.recognizer = recognizer
            recognizer.delegate = self
            print("[Captions] recognizer ready: \(self.language) on-device=\(recognizer.supportsOnDeviceRecognition)")
            return true
        }
        return recognizerAvailable
    }

    // MARK: - Lifecycle

    // Lifecycle entry points hop to main: `prepare()` can resume off-main, and
    // a background-thread `start` would schedule the restart Timer on a runloop
    // that never runs — captions would silently die at the ~60 s task limit.

    func setSource(_ newSource: Source) {
        onMain {
            guard newSource != self.source else { return }
            if self.isListening {
                self.stopInternal()
                self.source = newSource
                self.startInternal()
            } else {
                self.source = newSource
            }
        }
    }

    func start() {
        onMain { self.startInternal() }
    }

    func stop() {
        if Thread.isMainThread {
            stopInternal()
        } else {
            // Call finalization needs the flushed lines immediately so the
            // history coordinator cannot save a pre-stop snapshot.
            DispatchQueue.main.sync {
                self.stopInternal()
            }
        }
    }

    private func startInternal() {
        guard !isListening, recognizer != nil else { return }
        isListening = true
        lines.removeAll(keepingCapacity: true)

        if source == .local {
            startLocalCapture()
        }
        startRecognitionTaskInternal()
    }

    private func stopInternal() {
        restartTimer?.invalidate()
        restartTimer = nil
        retryTimer?.invalidate()
        retryTimer = nil
        partialSilenceTimer?.invalidate()
        partialSilenceTimer = nil

        commitPendingPartial()
        lines.removeAll { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

        currentTaskID = nil
        recognitionTask?.cancel()
        recognitionTask = nil

        let request = recognitionQueue.sync {
            let request = recognitionRequest
            recognitionRequest = nil
            return request
        }
        request?.endAudio()

        engine.inputNode.removeTap(onBus: 0)
        engine.stop()

        isListening = false
        retryAttempt = 0
    }

    func clear() {
        partialSilenceTimer?.invalidate()
        partialSilenceTimer = nil
        lines.removeAll()
    }

    // MARK: - Audio ingestion

    /// Feed for the `.remote` source. Runs on Agora's audio thread; the heavy
    /// work (conversion + appending) is moved to the capture queue.
    ///
    /// Agora hands over 16 kHz Int16-interleaved frames; the recognizer is fed
    /// standard Float32 buffers (the Apple-sample pattern) — some iOS builds
    /// silently produce zero recognition results from Int16 input.
    func appendRemotePCM(pointer: UnsafeMutablePointer<Int16>, samplesPerChannel: Int, channels: Int) {
        guard source == .remote else { return }

        let channelCount = max(channels, 1)
        let frames = samplesPerChannel
        let totalSamples = frames * channelCount
        guard frames > 0,
              let format = AVAudioFormat(
                  standardFormatWithSampleRate: Double(AgoraService.sampleRate),
                  channels: AVAudioChannelCount(channelCount)
              )
        else { return }

        var floats = [Float](repeating: 0, count: totalSamples)
        for i in 0..<totalSamples {
            let sample = pointer[i]
            floats[i] = max(-1.0, min(1.0, Float(sample) / 32767.0))
        }

        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return }
        buffer.frameLength = AVAudioFrameCount(frames)

        if let channelData = buffer.floatChannelData {
            if channelCount == 1 {
                let dst = channelData[0]
                for i in 0..<frames {
                    dst[i] = floats[i]
                }
            } else {
                for c in 0..<channelCount {
                    for i in 0..<frames {
                        channelData[c][i] = floats[i * channelCount + c]
                    }
                }
            }
        }

        captureQueue.async { [weak self] in
            self?.recognitionQueue.async {
                self?.recognitionRequest?.append(buffer)
            }
        }
    }

    /// Feed for the `.local` source (microphone tap).
    private func startLocalCapture() {
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            self?.recognitionQueue.async {
                self?.recognitionRequest?.append(buffer)
            }
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            reportError("Couldn't start the microphone: \(error.localizedDescription)")
        }
    }

    // MARK: - Recognition task

    private func makeRecognitionRequest() -> SFSpeechAudioBufferRecognitionRequest {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        if let recognizer, recognizer.supportsOnDeviceRecognition {
            // Keep audio on-device; also makes the ~1-minute session limit relevant.
            request.requiresOnDeviceRecognition = true
        }
        return request
    }

    private func makeTask(with request: SFSpeechAudioBufferRecognitionRequest) -> SFSpeechRecognitionTask {
        guard let recognizer else {
            fatalError("makeTask called without a recognizer")
        }

        let taskID = UUID()
        currentTaskID = taskID

        return recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }
            DispatchQueue.main.async {
                // Events from a superseded task (cancelled during restart or
                // stop) must not touch the current session's state.
                guard self.currentTaskID == taskID else { return }

                if let error {
                    // 216 = task canceled. We cancel tasks ourselves on restart,
                    // so treat it as a normal teardown, not a failure.
                    let nsError = error as NSError
                    if nsError.domain == "kAFAssistantErrorDomain" && nsError.code == 216 {
                        return
                    }
                    self.commitPendingPartial()
                    self.scheduleRecognitionRetry(after: error.localizedDescription)
                    return
                }
                guard let result else { return }
                self.digest(result)
            }
        }
    }

    private func startRecognitionTaskInternal() {
        guard recognizer != nil else { return }
        let request = makeRecognitionRequest()
        recognitionQueue.sync {
            recognitionRequest = request
        }
        recognitionTask = makeTask(with: request)
        scheduleRestartTimer()
    }

    private func scheduleRestartTimer() {
        restartTimer?.invalidate()
        restartTimer = Timer.scheduledTimer(withTimeInterval: Self.restartInterval, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.restartRecognitionTask()
        }
    }

    private func scheduleRecognitionRetry(after message: String) {
        guard isListening, recognizer != nil else { return }
        restartTimer?.invalidate()
        restartTimer = nil
        retryTimer?.invalidate()
        retryAttempt = min(retryAttempt + 1, 5)
        let delay = min(pow(2.0, Double(retryAttempt - 1)) * 0.25, 4.0)
        print("[Captions] recognition task error: \(message); retrying in \(delay)s")

        currentTaskID = nil
        recognitionTask = nil
        let request = recognitionQueue.sync {
            let request = recognitionRequest
            recognitionRequest = nil
            return request
        }
        request?.endAudio()

        retryTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self, self.isListening else { return }
            self.startRecognitionTaskInternal()
        }
    }

    /// End the current request and open a new one while preserving all settled
    /// lines. New audio is serialized behind the request swap, so it cannot
    /// append to a request that has already been ended.
    private func restartRecognitionTask() {
        guard isListening, recognizer != nil else { return }

        commitPendingPartial()

        let newRequest = makeRecognitionRequest()
        let oldRequest = recognitionQueue.sync {
            let oldRequest = recognitionRequest
            recognitionRequest = newRequest
            return oldRequest
        }
        let oldTask = recognitionTask

        recognitionTask = makeTask(with: newRequest)

        oldRequest?.endAudio()
        oldTask?.cancel()

        scheduleRestartTimer()
        retryAttempt = 0
    }

    private func digest(_ result: SFSpeechRecognitionResult) {
        let text = result.bestTranscription.formattedString
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        retryAttempt = 0

        if result.isFinal {
            partialSilenceTimer?.invalidate()
            partialSilenceTimer = nil
            if let last = lines.last, !last.isFinal {
                lines[lines.count - 1] = CaptionLine(id: last.id, text: text, isFinal: true, timestamp: last.timestamp)
            } else {
                lines.append(CaptionLine(text: text, isFinal: true))
            }
            // Do not wait for the 55-second timer before accepting the next
            // utterance. The completed line remains in the transcript while
            // the new task receives the next sentence.
            restartRecognitionTask()
        } else if let last = lines.last, !last.isFinal {
            lines[lines.count - 1] = CaptionLine(id: last.id, text: text, isFinal: false, timestamp: last.timestamp)
            schedulePartialCommit(for: lines[lines.count - 1])

            let wordCount = text.split { $0 == " " || $0 == "\n" }.count
            let age = Date().timeIntervalSince(last.timestamp)
            if age >= Self.maximumPartialInterval || wordCount >= Self.maximumPartialWords {
                restartRecognitionTask()
            }
        } else {
            // Recognition can begin with a partial result after a task
            // rotation. The line timestamp starts when speech is first seen,
            // not when the recognition task was created.
            lines.append(CaptionLine(text: text, isFinal: false, timestamp: Date()))
            schedulePartialCommit(for: lines[lines.count - 1])
        }

        if lines.count > 400 {
            lines.removeFirst(lines.count - 400)
        }
    }

    /// Commits a partial recognition line after a pause, then rotates the
    /// recognition request so the next sentence receives a fresh bubble.
    private func schedulePartialCommit(for line: CaptionLine) {
        partialSilenceTimer?.invalidate()
        partialSilenceTimer = Timer.scheduledTimer(
            withTimeInterval: Self.partialSilenceInterval,
            repeats: false
        ) { [weak self] _ in
            guard let self,
                  let current = self.lines.last,
                  current.id == line.id,
                  !current.isFinal,
                  current.text == line.text else { return }
            self.restartRecognitionTask()
        }
    }

    /// Converts the current partial line into a settled line. Empty lines are
    /// discarded instead of becoming blank chat messages.
    @discardableResult
    private func commitPendingPartial() -> Bool {
        guard let last = lines.last, !last.isFinal else { return false }
        let text = last.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            lines.removeLast()
            return false
        }
        lines[lines.count - 1] = CaptionLine(
            id: last.id,
            text: text,
            isFinal: true,
            timestamp: last.timestamp
        )
        return true
    }
}

// MARK: - SFSpeechRecognizerDelegate

extension CaptionService: SFSpeechRecognizerDelegate {
    func speechRecognizer(_ speechRecognizer: SFSpeechRecognizer, availabilityDidChange available: Bool) {
        DispatchQueue.main.async {
            if !available && self.isListening {
                self.reportError("Speech recognition became unavailable.")
                self.stopInternal()
            }
        }
    }
}
