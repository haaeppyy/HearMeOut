import AVFoundation
import Foundation

#if DEBUG

/// Phase 4 spike: determines whether `AVSpeechSynthesizer.write(_:toBufferCallback:)`
/// delivers real (non-empty) PCM buffers for a Personal Voice utterance.
///
/// This harness runs ONLY on a real iOS 17+ device — Personal Voice is
/// unavailable on Simulator, and `write()` buffer behavior for Personal Voice
/// is unknown until tested on device. Do not ship this file; it exists solely
/// to answer the spike question and then be removed.
///
/// Usage: instantiate `PersonalVoiceWriteSpike()` and call `run()` from a
/// button on a real device, then report the returned string verbatim.
actor PersonalVoiceWriteSpike {
    private let synth = AVSpeechSynthesizer()

    /// Runs the write() test against the first available Personal Voice.
    /// Returns a verbatim log string to report.
    func run(text: String = "This is a personal voice write buffer test.") async -> String {
        // All counter state is local to this call so the write() callback and
        // delegate closures can capture locals rather than actor-isolated state.
        var bufferCount = 0
        var totalFrames: AVAudioFrameCount = 0
        var formatsSeen = Set<String>()
        var emptyBuffers = 0
        var finishReceived = false
        var cancelReceived = false

        let status = await AVSpeechSynthesizer.requestPersonalVoiceAuthorization()
        guard status == .authorized else {
            return "Spike result: Not authorized (\(status)) — cannot test write() buffers."
        }

        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.voiceTraits.contains(.isPersonalVoice) }
        guard let voice = voices.first else {
            return "Spike result: Authorized but no personal voices available — cannot test write() buffers."
        }

        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate

        let delegate = SpikeDelegate(
            onFinish: { finishReceived = true },
            onCancel: { cancelReceived = true }
        )
        synth.delegate = delegate

        synth.write(utterance) { buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer else { return }
            bufferCount += 1
            formatsSeen.insert(pcm.format.debugDescription)
            totalFrames += pcm.frameLength
            if pcm.frameLength == 0 {
                emptyBuffers += 1
            }
        }

        // Allow the synthesizer time to render before sampling counters.
        try? await Task.sleep(nanoseconds: 5_000_000_000)

        let buffersAreReal = bufferCount > 0 && totalFrames > 0 && emptyBuffers < bufferCount
        return """
        Spike result (Personal Voice write() test):
        - authorization: \(status)
        - voice: \(voice.name) (\(voice.identifier))
        - buffers received: \(bufferCount)
        - total frames: \(totalFrames)
        - empty buffers: \(emptyBuffers)
        - formats seen: \(formatsSeen)
        - didFinish: \(finishReceived)
        - didCancel: \(cancelReceived)
        - buffersAreReal: \(buffersAreReal)
        """
    }
}
#endif

private final class SpikeDelegate: NSObject, AVSpeechSynthesizerDelegate {
    let onFinish: () -> Void
    let onCancel: () -> Void

    init(onFinish: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.onFinish = onFinish
        self.onCancel = onCancel
    }

    func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didFinish utterance: AVSpeechUtterance
    ) {
        onFinish()
    }

    func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didCancel utterance: AVSpeechUtterance
    ) {
        onCancel()
    }
}
