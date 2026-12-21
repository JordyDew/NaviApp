import AVFoundation

/// Speaks in Dutch with Navi's own voice and rate (from the settings), or with
/// VoiceOver's voice and rate when that is chosen.
final class Speaker {
    private let synthesizer = AVSpeechSynthesizer()

    init() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? session.setActive(true)
    }

    var isSpeaking: Bool { synthesizer.isSpeaking }

    /// Dutch voices on this device, for the settings screen.
    static var dutchVoices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("nl") }
            .sorted { ($0.language, $0.name) < ($1.language, $1.name) }
    }

    private var voice: AVSpeechSynthesisVoice? {
        let id = NaviSettings.shared.voiceIdentifier
        if !id.isEmpty, let chosen = AVSpeechSynthesisVoice(identifier: id) { return chosen }
        return AVSpeechSynthesisVoice(language: "nl-BE") ?? AVSpeechSynthesisVoice(language: "nl-NL")
    }

    /// Without `interrupt`, a message is dropped while something else is being said,
    /// so stale directions never pile up.
    func say(_ text: String, interrupt: Bool = false) {
        if interrupt {
            synthesizer.stopSpeaking(at: .immediate)
        } else if synthesizer.isSpeaking {
            return
        }
        let settings = NaviSettings.shared
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        if settings.useVoiceOverVoice {
            utterance.prefersAssistiveTechnologySettings = true
        } else {
            let minimum = AVSpeechUtteranceMinimumSpeechRate
            let maximum = AVSpeechUtteranceMaximumSpeechRate
            utterance.rate = minimum + (maximum - minimum) * Float(settings.speechRate)
        }
        synthesizer.speak(utterance)
    }
}
