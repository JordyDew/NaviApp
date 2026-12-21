import AVFoundation

/// How NaviApp shares audio with VoiceOver and other apps. Navi always mixes in and never
/// ducks or interrupts other audio: the app keeps its audio session active the whole
/// time, so ducking would keep VoiceOver muffled or silent for as long as Navi runs.
enum AudioSetup {
    /// `listening`: the microphone is on for voice commands.
    static func apply(listening: Bool) {
        let session = AVAudioSession.sharedInstance()
        if listening {
            try? session.setCategory(.playAndRecord, mode: .default,
                                     options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
        } else {
            try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        }
        try? session.setActive(true)
    }
}

/// Speaks in Dutch with Navi's own voice and rate (from the settings), or with
/// VoiceOver's voice and rate when that is chosen.
final class Speaker {
    private let synthesizer = AVSpeechSynthesizer()

    init() {
        AudioSetup.apply(listening: false)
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
