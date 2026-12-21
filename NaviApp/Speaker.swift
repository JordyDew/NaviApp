import AVFoundation

/// Speaks guidance in Dutch. Uses the VoiceOver voice and rate when VoiceOver is on.
final class Speaker {
    private let synthesizer = AVSpeechSynthesizer()
    private let voice = AVSpeechSynthesisVoice(language: "nl-BE") ?? AVSpeechSynthesisVoice(language: "nl-NL")

    init() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? session.setActive(true)
    }

    var isSpeaking: Bool { synthesizer.isSpeaking }

    /// Without `interrupt`, a message is dropped while something else is being said,
    /// so stale directions never pile up.
    func say(_ text: String, interrupt: Bool = false) {
        if interrupt {
            synthesizer.stopSpeaking(at: .immediate)
        } else if synthesizer.isSpeaking {
            return
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.prefersAssistiveTechnologySettings = true
        synthesizer.speak(utterance)
    }
}
